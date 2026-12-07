// Java Edition Play-state container slot helpers, drag-painting, close, and creative slots.
namespace java_proto;

import std;
import gameplay.blocks;
import gameplay.item;
import entity.drops;
import gameplay.crafting;
import gameplay.container;
import world.world;
import entity.player;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;
import protocol.java.play_actions_enchant;

// Java 26.3 (Protocol 777) clientbound ContainerClose packet ID.
const CB_PLAY_CONTAINER_CLOSE: i32 = 17; // 0x11 minecraft:container_close

// Java 26.3 (Protocol 777) minecraft:menu IDs not declared in play_actions_quickmove.
const MENU_TYPE_GENERIC_9X1:       i32 = 0;
const MENU_TYPE_GENERIC_9X2:       i32 = 1;
const MENU_TYPE_GENERIC_9X4:       i32 = 3;
const MENU_TYPE_GENERIC_9X5:       i32 = 4;
const MENU_TYPE_GENERIC_9X6:       i32 = 5;
const MENU_TYPE_GENERIC_3X3:       i32 = 6;
const MENU_TYPE_CRAFTER_3X3:       i32 = 7;
const MENU_TYPE_ANVIL:             i32 = 8;
const MENU_TYPE_BEACON:            i32 = 9;
const MENU_TYPE_GRINDSTONE:        i32 = 15;
const MENU_TYPE_HOPPER:            i32 = 16;
const MENU_TYPE_LECTERN:           i32 = 17;
const MENU_TYPE_LOOM:              i32 = 18;
const MENU_TYPE_MERCHANT:          i32 = 19;
const MENU_TYPE_SMITHING:          i32 = 21;
const MENU_TYPE_CARTOGRAPHY_TABLE: i32 = 23;
const MENU_TYPE_STONECUTTER:       i32 = 24;

// Per-connection transient workstation input slots (Anvil, Grindstone, Smithing, Stonecutter, Loom, Cartography, Beacon).
struct JavaWorkstationTemp {
    fd:          i64                = -1,
    slots:       item::ItemStack[4] = [item::ItemStack {}; 4],
    selected_id: i32                = 0,
}

// Per-block Crafter 3x3 grid storage keyed by (dim, x, y, z).
struct JavaCrafterState {
    dim:    i32                = 0,
    x:      i32                = 0,
    y:      i32                = 0,
    z:      i32                = 0,
    active: bool               = true,
    slots:  item::ItemStack[9] = [item::ItemStack {}; 9],
}

var g_jslots_ws_temp: JavaWorkstationTemp[>..] = [];
var g_java_crafters:  JavaCrafterState[>..]    = [];

// Hoisted non-aliasing module-level scratch buffers for Java container slot/drag/close packet assembly.
var g_jslots_eq_pkt:    u8[>..] = [];
var g_jslots_drag_pkt:  u8[>..] = [];
var g_jslots_close_pkt: u8[>..] = [];
var g_jslots_bname:     u8[>..] = [];

fn ensure_ws_temp_for_fd(fd: i64) -> i64 {
    for i in g_jslots_ws_temp.len {
        if g_jslots_ws_temp[i].fd == fd { return i; }
    }
    let idx = g_jslots_ws_temp.len;
    g_jslots_ws_temp.push(JavaWorkstationTemp { fd: fd });
    return idx;
}

fn find_java_crafter_dim(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    for i in g_java_crafters.len {
        if g_java_crafters[i].active && g_java_crafters[i].dim == dim
            && g_java_crafters[i].x == x && g_java_crafters[i].y == y && g_java_crafters[i].z == z
        {
            return i;
        }
    }
    return -1;
}

fn ensure_java_crafter_dim(dim: i32, x: i32, y: i32, z: i32) -> i64 {
    let idx = find_java_crafter_dim(dim, x, y, z);
    if idx >= 0 { return idx; }
    for i in g_java_crafters.len {
        if !g_java_crafters[i].active {
            g_java_crafters[i] = JavaCrafterState { dim: dim, x: x, y: y, z: z, active: true };
            return i;
        }
    }
    let nidx = g_java_crafters.len;
    g_java_crafters.push(JavaCrafterState { dim: dim, x: x, y: y, z: z, active: true });
    return nidx;
}

// Verify the world block at (c.open_dim, c.open_bx/by/bz) still exists and matches c.open_window_type.
fn java_open_container_block_matches(c: JavaConn&, w: world::World&) -> bool {
    let blk = world::get_block_dim(w, c.open_dim, c.open_bx, c.open_by, c.open_bz);
    if blocks::is_air_like(blk) { return false; }
    g_jslots_bname.clear();
    blocks::append_name(blk, g_jslots_bname);
    let wt = c.open_window_type;
    if wt == MENU_TYPE_CRAFTING {
        return blk == blocks::CRAFTING_TABLE || g_jslots_bname == "minecraft:crafting_table";
    }
    if wt == MENU_TYPE_GENERIC_9X3 {
        if c.open_is_ender_chest {
            return g_jslots_bname == "minecraft:ender_chest";
        }
        return blk == blocks::CHEST || g_jslots_bname == "minecraft:chest" || g_jslots_bname == "minecraft:trapped_chest" || g_jslots_bname == "minecraft:barrel";
    }
    if wt == MENU_TYPE_GENERIC_9X6 {
        return blk == blocks::CHEST || g_jslots_bname == "minecraft:chest" || g_jslots_bname == "minecraft:trapped_chest";
    }
    if wt == MENU_TYPE_SHULKER_BOX {
        return g_jslots_bname.len >= 11 && g_jslots_bname[g_jslots_bname.len - 11..] == "shulker_box";
    }
    if wt == MENU_TYPE_FURNACE {
        return blk == blocks::FURNACE || blk == blocks::FURNACE_LIT || g_jslots_bname == "minecraft:furnace";
    }
    if wt == MENU_TYPE_BLAST_FURNACE {
        return g_jslots_bname == "minecraft:blast_furnace";
    }
    if wt == MENU_TYPE_SMOKER {
        return g_jslots_bname == "minecraft:smoker";
    }
    if wt == MENU_TYPE_ENCHANTMENT {
        return g_jslots_bname == "minecraft:enchanting_table";
    }
    if wt == MENU_TYPE_BREWING_STAND {
        return g_jslots_bname == "minecraft:brewing_stand";
    }
    if wt == MENU_TYPE_ANVIL {
        return g_jslots_bname == "minecraft:anvil" || g_jslots_bname == "minecraft:chipped_anvil" || g_jslots_bname == "minecraft:damaged_anvil";
    }
    if wt == MENU_TYPE_GRINDSTONE {
        return g_jslots_bname == "minecraft:grindstone";
    }
    if wt == MENU_TYPE_SMITHING {
        return g_jslots_bname == "minecraft:smithing_table";
    }
    if wt == MENU_TYPE_STONECUTTER {
        return g_jslots_bname == "minecraft:stonecutter";
    }
    if wt == MENU_TYPE_LOOM {
        return g_jslots_bname == "minecraft:loom";
    }
    if wt == MENU_TYPE_CARTOGRAPHY_TABLE {
        return g_jslots_bname == "minecraft:cartography_table";
    }
    if wt == MENU_TYPE_BEACON {
        return g_jslots_bname == "minecraft:beacon";
    }
    if wt == MENU_TYPE_HOPPER {
        return g_jslots_bname == "minecraft:hopper";
    }
    if wt == MENU_TYPE_GENERIC_3X3 {
        return g_jslots_bname == "minecraft:dispenser" || g_jslots_bname == "minecraft:dropper";
    }
    if wt == MENU_TYPE_CRAFTER_3X3 {
        return g_jslots_bname == "minecraft:crafter";
    }
    if wt == MENU_TYPE_LECTERN {
        return g_jslots_bname == "minecraft:lectern";
    }
    return false;
}

// Vanilla Java 26.3 AbstractContainerMenu.stillValid: dimension equality, Player.canInteractWithBlock(pos, 4.0)
// reach check (Creative 5.0+4.0, Survival/Adventure 4.5+4.0; strict `<` rejects NaN/Inf), and block-existence check.
fn java_open_container_still_valid(c: JavaConn&, w: world::World&, p: player::Player&) -> bool {
    if c.open_window_id <= 0 || c.open_dim != p.dim { return false; }
    let eye_off: f64 = if p.sleeping {
        0.2
    } else if p.swimming || p.elytra_flying {
        0.4
    } else if p.sneaking {
        1.27
    } else {
        1.62
    };
    let ex = p.x;
    let ey = p.y + eye_off;
    let ez = p.z;
    let min_x = c.open_bx + 0.0;
    let max_x = c.open_bx + 1.0;
    let min_y = c.open_by + 0.0;
    let max_y = c.open_by + 1.0;
    let min_z = c.open_bz + 0.0;
    let max_z = c.open_bz + 1.0;
    let cx = if ex < min_x { min_x } else if ex > max_x { max_x } else { ex };
    let cy = if ey < min_y { min_y } else if ey > max_y { max_y } else { ey };
    let cz = if ez < min_z { min_z } else if ez > max_z { max_z } else { ez };
    let dx = cx - ex;
    let dy = cy - ey;
    let dz = cz - ez;
    let max_range = (if p.gamemode == GM_CREATIVE { 5.0 } else { 4.5 }) + 4.0;
    if !(dx * dx + dy * dy + dz * dz < max_range * max_range) {
        return false;
    }
    return java_open_container_block_matches(c, w);
}

// Force-close an invalid/out-of-reach/broken container: emit CB_PLAY_CONTAINER_CLOSE (0x11)
// and run handle_container_close to return held/transient items and clear window state.
fn force_close_invalid_container(
    c:          JavaConn&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    let old_wid = c.open_window_id;
    if old_wid > 0 {
        g_jslots_close_pkt.clear();
        var cbody: u8[>..] = [];
        codec::write_i32(cbody, old_wid);
        codec::frame_java_packet(g_jslots_close_pkt, CB_PLAY_CONTAINER_CLOSE, cbody);
        send_conn(c, g_jslots_close_pkt);
    }
    handle_container_close(c, pmgr, drop_store);
}

// Reports whether two non-empty ItemStacks can merge (matching item_id, durability, and potion_id).
fn jslots_can_stack(a: item::ItemStack, b: item::ItemStack) -> bool {
    return a.item_id == b.item_id && a.durability == b.durability && a.potion_id == b.potion_id;
}

// Clones an ItemStack with a new count, preserving durability and potion_id metadata.
fn jslots_with_count(src: item::ItemStack, count: u8) -> item::ItemStack {
    return item::ItemStack {
        item_id:    src.item_id,
        count:      count,
        durability: src.durability,
        potion_id:  src.potion_id,
    };
}

// Broadcast mainhand, offhand, and armor equipment updates immediately to other Java players in the same dimension.
fn broadcast_player_equipment(s: Server&, pmgr: player::Manager&, c: JavaConn&) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    let p .= pmgr.players[c.player_idx];
    let pdim = p.dim;
    let slot = if p.selected_slot < player::HOTBAR_SIZE { p.selected_slot as i64 } else { 0 };
    g_jslots_eq_pkt.clear();
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 0, p.inventory[slot]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 1, p.inventory[player::SLOT_OFFHAND_LEGACY]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 2, p.inventory[player::SLOT_BOOTS]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 3, p.inventory[player::SLOT_LEGGINGS]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 4, p.inventory[player::SLOT_CHESTPLATE]);
    java_packets::encode_set_equipment(g_jslots_eq_pkt, p.entity_id, 5, p.inventory[player::SLOT_HELMET]);
    broadcast_play_except_dim(s, pmgr, pdim, c.fd, g_jslots_eq_pkt);
}

// Apply vanilla left-click (merge/swap) and right-click (split-half / place-1) container slot click.
fn apply_slot_click(slot_st: item::ItemStack&, cursor: item::ItemStack&, button: i8) {
    if button != 0 && button != 1 { return; }
    if button == 1 {
        // Right-click: split stack if cursor empty, or place 1 item from cursor
        if item::is_empty(cursor) {
            if !item::is_empty(slot_st) {
                let take = (slot_st.count + 1) / 2;
                let rem = slot_st.count - take;
                cursor = jslots_with_count(slot_st, take);
                if rem <= 0 {
                    slot_st = item::empty_stack();
                } else {
                    slot_st.count = rem;
                }
            }
        } else if item::is_empty(slot_st) {
            slot_st = jslots_with_count(cursor, 1);
            if cursor.count <= 1 {
                cursor = item::empty_stack();
            } else {
                cursor.count--;
            }
        } else if jslots_can_stack(slot_st, cursor) {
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
    // Left-click: merge same item stack (matching durability and potion_id) up to max_stack, otherwise swap
    if !item::is_empty(cursor) && !item::is_empty(slot_st) && jslots_can_stack(slot_st, cursor) {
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

// Helper: clone a full max_stack (capped by `max_add` when > 0) into `dst` without draining `cursor` for Creative middle-drag.
fn apply_drag_add_creative(dst: item::ItemStack&, cursor: item::ItemStack, max_add: i32 = 0) -> bool {
    if item::is_empty(cursor) { return false; }
    let max_st:   i32 = item::props(cursor.item_id).max_stack;
    let base_cap: i32 = if max_st > 0 && max_st <= 99 { max_st } else { 64 };
    let eff_cap:  i32 = if max_add > 0 && max_add < base_cap { max_add } else { base_cap };
    let cap:      u8  = eff_cap as u8;
    if item::is_empty(dst) || jslots_can_stack(dst, cursor) {
        dst = jslots_with_count(cursor, cap);
        return true;
    }
    return false;
}

// Helper: add `add_cnt` of `cursor` into `dst` (respecting max_stack) for QUICK_CRAFT drag distribution.
fn apply_drag_add(dst: item::ItemStack&, cursor: item::ItemStack&, add_cnt: i32, creative_clone: bool = false) -> bool {
    if add_cnt <= 0 || item::is_empty(cursor) { return false; }
    if creative_clone { return apply_drag_add_creative(dst, cursor, add_cnt); }
    let max_st: i32 = item::props(cursor.item_id).max_stack;
    if item::is_empty(dst) {
        let take = min(add_cnt, min(cursor.count as i32, max_st));
        if take <= 0 { return false; }
        dst = jslots_with_count(cursor, take as u8);
        if take >= cursor.count {
            cursor = item::empty_stack();
        } else {
            cursor.count -= take as u8;
        }
        return true;
    }
    if jslots_can_stack(dst, cursor) {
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
    w:          world::World&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
    containers: container::Store&,
) {
    if button < 0 || button > 10 {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    let stage = button % 4;
    let dmode = button / 4; // 0=left (even split), 1=right (1 each), 2=middle (creative full)
    if stage > 2 || dmode > 2 {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    if stage == 0 {
        if c.player_idx < 0 || c.player_idx >= pmgr.players.len {
            c.drag_active = false;
            c.drag_slots.clear();
            return;
        }
        if dmode == 2 && pmgr.players[c.player_idx].gamemode != GM_CREATIVE {
            c.drag_active = false;
            c.drag_slots.clear();
            return;
        }
        c.drag_active = true;
        c.drag_mode = dmode;
        c.drag_win_id = win_id;
        c.drag_slots.clear();
        return;
    }
    if stage == 1 {
        if !c.drag_active || c.drag_win_id != win_id || dmode != c.drag_mode || slot < 0 { return; }
        if dmode != 2 && (item::is_empty(c.cursor) || c.drag_slots.len >= c.cursor.count) {
            return;
        }
        for existing in c.drag_slots {
            if existing == slot { return; }
        }
        if c.drag_slots.len < 64 {
            c.drag_slots.push(slot);
        }
        return;
    }
    if stage != 2 || dmode != c.drag_mode {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    if !c.drag_active || c.drag_win_id != win_id || c.drag_slots.len == 0 || item::is_empty(c.cursor) {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    let is_player_win = win_id == 0;
    if !is_player_win {
        if c.open_window_id <= 0 || win_id != c.open_window_id {
            c.drag_active = false;
            c.drag_slots.clear();
            return;
        }
        if !java_open_container_still_valid(c, w, pmgr.players[c.player_idx]) {
            force_close_invalid_container(c, pmgr, drop_store);
            return;
        }
    }
    let has_open_win = !is_player_win && c.open_window_id > 0 && win_id == c.open_window_id;
    let is_table = has_open_win && c.open_window_type == MENU_TYPE_CRAFTING;
    let is_chest = has_open_win && (c.open_window_type == MENU_TYPE_GENERIC_9X3 || c.open_window_type == MENU_TYPE_SHULKER_BOX);
    let is_furnace = has_open_win && (c.open_window_type == MENU_TYPE_FURNACE || c.open_window_type == MENU_TYPE_BLAST_FURNACE || c.open_window_type == MENU_TYPE_SMOKER);
    let is_brewing = has_open_win && c.open_window_type == MENU_TYPE_BREWING_STAND;
    let is_enchant = has_open_win && c.open_window_type == MENU_TYPE_ENCHANTMENT;
    let is_hopper = has_open_win && c.open_window_type == MENU_TYPE_HOPPER;
    let is_dispenser = has_open_win && c.open_window_type == MENU_TYPE_GENERIC_3X3;
    let is_crafter = has_open_win && c.open_window_type == MENU_TYPE_CRAFTER_3X3;
    let is_ws_temp = has_open_win && (c.open_window_type == MENU_TYPE_ANVIL
        || c.open_window_type == MENU_TYPE_GRINDSTONE
        || c.open_window_type == MENU_TYPE_SMITHING
        || c.open_window_type == MENU_TYPE_STONECUTTER
        || c.open_window_type == MENU_TYPE_LOOM
        || c.open_window_type == MENU_TYPE_CARTOGRAPHY_TABLE
        || c.open_window_type == MENU_TYPE_BEACON);
    if c.drag_mode == 2 && pmgr.players[c.player_idx].gamemode != GM_CREATIVE {
        c.drag_active = false;
        c.drag_slots.clear();
        return;
    }
    let creative_clone = c.drag_mode == 2 && pmgr.players[c.player_idx].gamemode == GM_CREATIVE;
    let nslots = c.drag_slots.len as i32;
    let per_slot: i32 = if c.drag_mode == 1 {
        1
    } else if creative_clone {
        item::props(c.cursor.item_id).max_stack
    } else {
        c.cursor.count / nslots
    };
    g_jslots_drag_pkt.clear();
    if per_slot > 0 {
        for s_raw in c.drag_slots {
            if item::is_empty(c.cursor) { break; }
            let sl = s_raw;
            if is_chest {
                if sl >= 0 && sl < CHEST_SLOT_COUNT {
                    if c.open_is_ender_chest {
                        if apply_drag_add(pmgr.players[c.player_idx].ender_chest[sl], c.cursor, per_slot, creative_clone) {
                            let st = pmgr.players[c.player_idx].ender_chest[sl];
                            java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                        }
                    } else if !(c.open_window_type == MENU_TYPE_SHULKER_BOX && !container::shulker_can_insert(c.cursor.item_id)) {
                        let cidx = container::find_chest_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
                        if cidx >= 0 && cidx < containers.chests.len && apply_drag_add(containers.chests[cidx].slots[sl], c.cursor, per_slot, creative_clone) {
                            containers.dirty = true;
                            let st = containers.chests[cidx].slots[sl];
                            java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                        }
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 54 && sl <= 62 { inv_idx = sl - 54; }
                    else if sl >= 27 && sl <= 53 { inv_idx = sl - 18; }
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY {
                        let armor_ok = inv_idx < player::SLOT_BOOTS || inv_idx > player::SLOT_HELMET || can_place_in_armor_slot(inv_idx, c.cursor.item_id);
                        if armor_ok && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot, creative_clone) {
                            let st = pmgr.players[c.player_idx].inventory[inv_idx];
                            java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                        }
                    }
                }
            } else if is_furnace {
                let fidx = container::find_furnace_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
                if fidx < 0 || fidx >= containers.furnaces.len { continue; }
                if sl == 0 {
                    if apply_drag_add(containers.furnaces[fidx].input, c.cursor, per_slot, creative_clone) {
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].input;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 0, st);
                    }
                } else if sl == 1 {
                    let is_fuel = container::fuel_burn_ticks(c.cursor.item_id) > 0;
                    let is_empty_bucket = !is_fuel
                        && c.cursor.item_id == item::id_by_name("minecraft:bucket")
                        && item::is_empty(containers.furnaces[fidx].fuel);
                    let fuel_add: i32 = if is_empty_bucket { 1 } else { per_slot };
                    if (is_fuel || is_empty_bucket) && apply_drag_add(containers.furnaces[fidx].fuel, c.cursor, fuel_add, creative_clone) {
                        containers.dirty = true;
                        let st = containers.furnaces[fidx].fuel;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 1, st);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if sl >= 30 && sl <= 38 { inv_idx = sl - 30; }
                    else if sl >= 3 && sl <= 29 { inv_idx = sl + 6; }
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot, creative_clone) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                }
            } else if is_brewing {
                let bidx = ensure_java_brewing_stand_dim(c.open_dim, c.open_bx, c.open_by, c.open_bz);
                if sl == BREWING_SLOT_INGREDIENT {
                    if is_brewing_ingredient_item(c.cursor.item_id) && apply_drag_add(g_java_brewing_stands[bidx].data.ingredient, c.cursor, per_slot, creative_clone) {
                        let st = g_java_brewing_stands[bidx].data.ingredient;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                } else if sl == BREWING_SLOT_FUEL {
                    if is_brewing_fuel_item(c.cursor.item_id) && apply_drag_add(g_java_brewing_stands[bidx].data.fuel, c.cursor, per_slot, creative_clone) {
                        let st = g_java_brewing_stands[bidx].data.fuel;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                } else if sl >= 5 && sl <= 40 {
                    let inv_idx: i64 = if sl >= 32 { sl - 32 } else { sl + 4 };
                    if apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot, creative_clone) {
                        let st = pmgr.players[c.player_idx].inventory[inv_idx];
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                }
            } else if is_enchant {
                if sl == 1 {
                    let lapis_id = item::id_by_name("minecraft:lapis_lazuli");
                    if lapis_id != item::ITEM_AIR && c.cursor.item_id == lapis_id && apply_drag_add(c.enchant_slots[1], c.cursor, per_slot, creative_clone) {
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 1, c.enchant_slots[1]);
                    }
                } else if sl >= 2 && sl <= 37 {
                    let inv_idx: i64 = if sl >= 29 { sl - 29 } else { sl + 7 };
                    if apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot, creative_clone) {
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, pmgr.players[c.player_idx].inventory[inv_idx]);
                    }
                }
            } else if is_hopper {
                let hidx = container::ensure_hopper_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz);
                if sl >= 0 && sl < 5 {
                    if apply_drag_add(containers.hoppers[hidx].slots[sl], c.cursor, per_slot, creative_clone) {
                        containers.dirty = true;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, containers.hoppers[hidx].slots[sl]);
                    }
                } else if sl >= 5 && sl <= 40 {
                    let inv_idx: i64 = if sl >= 32 { sl - 32 } else { sl + 4 };
                    if apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot, creative_clone) {
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, pmgr.players[c.player_idx].inventory[inv_idx]);
                    }
                }
            } else if is_dispenser {
                let blk = world::get_block_dim(w, c.open_dim, c.open_bx, c.open_by, c.open_bz);
                g_jslots_bname.clear();
                blocks::append_name(blk, g_jslots_bname);
                let is_dropper = g_jslots_bname == "minecraft:dropper";
                let didx = container::ensure_dispenser_dim(containers, c.open_dim, c.open_bx, c.open_by, c.open_bz, is_dropper);
                if sl >= 0 && sl < 9 {
                    if apply_drag_add(containers.dispensers[didx].slots[sl], c.cursor, per_slot, creative_clone) {
                        containers.dirty = true;
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, containers.dispensers[didx].slots[sl]);
                    }
                } else if sl >= 9 && sl <= 44 {
                    let inv_idx: i64 = if sl >= 36 { sl - 36 } else { sl };
                    if apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot, creative_clone) {
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, pmgr.players[c.player_idx].inventory[inv_idx]);
                    }
                }
            } else if is_crafter {
                let cridx = ensure_java_crafter_dim(c.open_dim, c.open_bx, c.open_by, c.open_bz);
                if sl >= 0 && sl < 9 {
                    if apply_drag_add(g_java_crafters[cridx].slots[sl], c.cursor, per_slot, creative_clone) {
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, g_java_crafters[cridx].slots[sl]);
                    }
                } else if sl >= 9 && sl <= 44 {
                    let inv_idx: i64 = if sl >= 36 { sl - 36 } else { sl };
                    if apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot, creative_clone) {
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, pmgr.players[c.player_idx].inventory[inv_idx]);
                    }
                }
            } else if is_ws_temp {
                let wt = c.open_window_type;
                let top_slots: i16 = if wt == MENU_TYPE_BEACON {
                    1
                } else if wt == MENU_TYPE_STONECUTTER {
                    2
                } else if wt == MENU_TYPE_SMITHING || wt == MENU_TYPE_LOOM {
                    4
                } else {
                    3
                };
                let input_cnt: i16 = if wt == MENU_TYPE_BEACON { 1 } else { top_slots - 1 };
                let ti = ensure_ws_temp_for_fd(c.fd);
                if sl >= 0 && sl < input_cnt {
                    if wt == MENU_TYPE_BEACON {
                        if item::is_empty(g_jslots_ws_temp[ti].slots[0]) && container::is_beacon_payment_item(c.cursor.item_id) {
                            if apply_drag_add(g_jslots_ws_temp[ti].slots[0], c.cursor, 1, creative_clone) {
                                java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 0, g_jslots_ws_temp[ti].slots[0]);
                            }
                        }
                    } else if apply_drag_add(g_jslots_ws_temp[ti].slots[sl], c.cursor, per_slot, creative_clone) {
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, g_jslots_ws_temp[ti].slots[sl]);
                    }
                } else if sl >= top_slots && sl < top_slots + 36 {
                    let rel = sl - top_slots;
                    let inv_idx: i64 = if rel >= 27 { rel - 27 } else { rel + 9 };
                    if apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, per_slot, creative_clone) {
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, pmgr.players[c.player_idx].inventory[inv_idx]);
                    }
                }
            } else if is_player_win || is_table {
                let grid_cnt: i16 = if is_table { 9 } else { 4 };
                if sl >= 1 && sl <= grid_cnt {
                    let gidx = (sl - 1) as i64;
                    if apply_drag_add(c.craft_grid[gidx], c.cursor, per_slot, creative_clone) {
                        let st = c.craft_grid[gidx];
                        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                    }
                } else {
                    var inv_idx: i64 = -1;
                    if is_player_win {
                        if sl >= 36 && sl <= 44 { inv_idx = sl - 36; }
                        else if sl >= 9 && sl <= 35 { inv_idx = sl; }
                        else if sl >= 5 && sl <= 8 { inv_idx = 39 - (sl - 5); }
                        else if sl == 45 { inv_idx = player::SLOT_OFFHAND_LEGACY; }
                    } else {
                        if sl >= 37 && sl <= 45 { inv_idx = sl - 37; }
                        else if sl >= 10 && sl <= 36 { inv_idx = sl - 1; }
                    }
                    if inv_idx >= 0 && inv_idx <= player::SLOT_OFFHAND_LEGACY {
                        let is_armor = inv_idx >= player::SLOT_BOOTS && inv_idx <= player::SLOT_HELMET;
                        let armor_ok = !is_armor || (can_place_in_armor_slot(inv_idx, c.cursor.item_id) && item::is_empty(pmgr.players[c.player_idx].inventory[inv_idx]));
                        let slot_add = if is_armor { 1 } else { per_slot };
                        if armor_ok && apply_drag_add(pmgr.players[c.player_idx].inventory[inv_idx], c.cursor, slot_add, creative_clone) {
                            let st = pmgr.players[c.player_idx].inventory[inv_idx];
                            java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, sl, st);
                        }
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
        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 0, preview);
    } else if is_crafter {
        let cridx = ensure_java_crafter_dim(c.open_dim, c.open_bx, c.open_by, c.open_bz);
        let preview = crafting::preview_stacks(g_java_crafters[cridx].slots[..9], 3, 3);
        java_packets::encode_set_container_slot_stack(g_jslots_drag_pkt, win_id, c.state_id, 45, preview);
    }
    java_packets::encode_set_cursor_item(g_jslots_drag_pkt, c.cursor);
    send_conn(c, g_jslots_drag_pkt);
    c.drag_active = false;
    c.drag_slots.clear();
}

fn handle_container_close(
    c:          JavaConn&,
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    // Return any held cursor, crafting grid, or enchanting table items back to player inventory,
    // dropping exact leftovers into the world when full, and explicitly clear client cursor/crafting slots.
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len {
        c.drag_active = false;
        c.drag_slots.clear();
        c.open_window_id = 0;
        c.open_window_type = 0;
        c.open_is_ender_chest = false;
        return;
    }
    let p_cl .= pmgr.players[c.player_idx];
    if !item::is_empty(c.cursor) {
        let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.cursor);
        if rem > 0 {
            let dstack = jslots_with_count(c.cursor, rem);
            let _ = drops::spawn_from_player_dim(drop_store, p_cl.dim, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
        }
        c.cursor = item::empty_stack();
    }
    for i in 9 {
        if !item::is_empty(c.craft_grid[i]) {
            let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.craft_grid[i]);
            if rem > 0 {
                let dstack = jslots_with_count(c.craft_grid[i], rem);
                let _ = drops::spawn_from_player_dim(drop_store, p_cl.dim, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
            }
            c.craft_grid[i] = item::empty_stack();
        }
    }
    for ei in 2 {
        if !item::is_empty(c.enchant_slots[ei]) {
            let rem = player::give_item_remainder(pmgr.players[c.player_idx], c.enchant_slots[ei]);
            if rem > 0 {
                let dstack = jslots_with_count(c.enchant_slots[ei], rem);
                let _ = drops::spawn_from_player_dim(drop_store, p_cl.dim, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
            }
            c.enchant_slots[ei] = item::empty_stack();
        }
    }
    for ti in g_jslots_ws_temp.len {
        if g_jslots_ws_temp[ti].fd == c.fd {
            for si in 4 {
                if !item::is_empty(g_jslots_ws_temp[ti].slots[si]) {
                    let rem = player::give_item_remainder(pmgr.players[c.player_idx], g_jslots_ws_temp[ti].slots[si]);
                    if rem > 0 {
                        let dstack = jslots_with_count(g_jslots_ws_temp[ti].slots[si], rem);
                        let _ = drops::spawn_from_player_dim(drop_store, p_cl.dim, p_cl.x, p_cl.y + 1.32, p_cl.z, p_cl.pitch, p_cl.yaw, dstack);
                    }
                    g_jslots_ws_temp[ti].slots[si] = item::empty_stack();
                }
            }
            g_jslots_ws_temp[ti].selected_id = 0;
            break;
        }
    }
    c.drag_active = false;
    c.drag_slots.clear();
    c.open_window_id = 0;
    c.open_window_type = 0;
    c.open_is_ender_chest = false;
    c.state_id++;
    g_jslots_close_pkt.clear();
    // Always send SetCursorItem(empty) (Protocol 777 ID 98) and clear crafting slots 0..4 on
    // container close so the client never retains a ghost carried or crafting item.
    java_packets::encode_set_cursor_item(g_jslots_close_pkt, item::empty_stack());
    for gi in 5 {
        java_packets::encode_set_container_slot(g_jslots_close_pkt, 0, c.state_id, gi as i16, item::ITEM_AIR, 0);
    }
    send_conn(c, g_jslots_close_pkt);
    sync_hotbar(c, pmgr.players[c.player_idx]);
}

fn handle_set_creative_slot(
    c:          JavaConn&,
    payload:    const u8[:],
    pmgr:       player::Manager&,
    drop_store: drops::Store&,
) {
    if c.player_idx < 0 || c.player_idx >= pmgr.players.len { return; }
    if !pmgr.players[c.player_idx].alive || pmgr.players[c.player_idx].gamemode != GM_CREATIVE { return; }
    let wslot, iid, cnt, ok = java_packets::decode_set_creative_slot(payload);
    if !ok { return; }
    var stack = item::empty_stack();
    if iid > 0 && (iid as i64) < item::count() && cnt > 0 {
        let max_s = item::props(iid as u16).max_stack;
        let cap:         i32 = if max_s > 0 && max_s <= 99 { max_s } else { 64 };
        let clamped_cnt: i32 = if cnt > cap { cap } else { cnt };
        stack = item::ItemStack { item_id: iid as u16, count: clamped_cnt as u8 };
    }
    if wslot == -1 {
        if !item::is_empty(stack) {
            let p .= pmgr.players[c.player_idx];
            let _ = drops::spawn_from_player_dim(drop_store, p.dim, p.x, p.y + 1.32, p.z, p.pitch, p.yaw, stack);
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
            let is_armor = idx >= player::SLOT_BOOTS && idx <= player::SLOT_HELMET;
            if is_armor && !item::is_empty(stack) {
                if !can_place_in_armor_slot(idx, stack.item_id) { return; }
                stack.count = 1;
            }
            pmgr.players[c.player_idx].inventory[idx] = stack;
        }
    }
}
