// Java Edition vanilla shift-click (QUICK_MOVE), double-click (PICKUP_ALL), and shared play constants.
namespace java_proto;

import gameplay.blocks;
import gameplay.item;
import gameplay.crafting;
import gameplay.container;
import entity.player;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;

// Vanilla gamemode ordinals.
const GM_SURVIVAL:  i32 = 0;
const GM_CREATIVE:  i32 = 1;
const GM_ADVENTURE: i32 = 2;
const GM_SPECTATOR: i32 = 3;

// Vanilla Java 26.3 sound source categories.
const SOUND_CAT_BLOCKS:  i32 = 4;
const SOUND_CAT_PLAYERS: i32 = 7;

// Vanilla Java 26.3 entity animation & game/entity event IDs.
const ANIM_SWING_MAIN_HAND:       u8 = 0;
const ANIM_CRIT_EFFECT:           u8 = 4;
const GAME_EVENT_CHANGE_GAMEMODE: u8 = 3;
const ENTITY_EVENT_OP_LEVEL_BASE: u8 = 24;

// Java 26.3 (Protocol 777) minecraft:menu registry IDs used by container handlers.
const MENU_TYPE_GENERIC_9X3:   i32 = 2;
const MENU_TYPE_BLAST_FURNACE: i32 = 10;
const MENU_TYPE_BREWING_STAND: i32 = 11;
const MENU_TYPE_CRAFTING:      i32 = 12;
const MENU_TYPE_ENCHANTMENT:   i32 = 13;
const MENU_TYPE_FURNACE:       i32 = 14;
const MENU_TYPE_SHULKER_BOX:   i32 = 20;
const MENU_TYPE_SMOKER:        i32 = 22;

// Java 26.3 ContainerClick modes, special slots, and button indices.
const CLICK_MODE_PICKUP:       i32 = 0;
const CLICK_MODE_QUICK_MOVE:   i32 = 1;
const CLICK_MODE_SWAP:         i32 = 2;
const CLICK_MODE_THROW:        i32 = 4;
const CLICK_MODE_QUICK_CRAFT:  i32 = 5;
const CLICK_MODE_PICKUP_ALL:   i32 = 6;
const CONTAINER_SLOT_OUTSIDE:  i16 = -999;
const SWAP_BUTTON_OFFHAND:     i8  = 40;
const CHEST_SLOT_COUNT:        i64 = 27;
const BREWING_BOTTLE_COUNT:    i64 = 3;
const BREWING_SLOT_INGREDIENT: i16 = 3;
const BREWING_SLOT_FUEL:       i16 = 4;

// Java 26.3 Serverbound Play packet IDs not declared in java_packets::constants.
const SB_PLAY_CHUNK_BATCH_RECEIVED: i32 = 11; // 0x0B minecraft:chunk_batch_received
const SB_PLAY_CLIENT_TICK_END:      i32 = 13; // 0x0D minecraft:client_tick_end
const SB_PLAY_PLAYER_LOADED:        i32 = 44; // 0x2C minecraft:player_loaded

// Java 26.3 Serverbound PlayerInput / PlayerAbilities / PlayerCommand / PlayerAction bitfields & ordinals.
const INPUT_FLAG_FORWARD:           u8  = 0x01;
const INPUT_FLAG_BACKWARD:          u8  = 0x02;
const INPUT_FLAG_SNEAK:             u8  = 0x20;
const INPUT_FLAG_SPRINT:            u8  = 0x40;
const ABILITY_FLAG_FLYING:          u8  = 0x02;
const PLAYER_CMD_START_SPRINTING:   i32 = 1;
const PLAYER_CMD_STOP_SPRINTING:    i32 = 2;
const PLAYER_CMD_START_RIDING_JUMP: i32 = 3;
const PLAYER_ACTION_START_DESTROY:  i32 = 0;
const PLAYER_ACTION_STOP_DESTROY:   i32 = 3;

// Hoisted non-aliasing module-level scratch buffers for Java container inventory/cursor sync packets.
var g_jqm_cursor_pkt: u8[>..] = [];
var g_jqm_win_pkt:    u8[>..] = [];

fn qm_ends_with(hay: const u8[:], suffix: const u8[:]) -> bool {
    if suffix.len == 0 || hay.len < suffix.len { return false; }
    let base = hay.len - suffix.len;
    for i in suffix.len {
        if hay[base + i] != suffix[i] { return false; }
    }
    return true;
}

// Returns internal player.inventory armor slot (36..39) for an armor item, or -1 if not equippable armor.
fn armor_slot_for_item(item_id: u16) -> i64 {
    if item_id == item::ITEM_AIR { return -1; }
    let nm = item::props(item_id).name;
    if qm_ends_with(nm, "_helmet") || nm == "minecraft:turtle_helmet" || nm == "minecraft:carved_pumpkin" || qm_ends_with(nm, "_skull") || qm_ends_with(nm, "_head") {
        return player::SLOT_HELMET;
    }
    if qm_ends_with(nm, "_chestplate") || nm == "minecraft:elytra" {
        return player::SLOT_CHESTPLATE;
    }
    if qm_ends_with(nm, "_leggings") {
        return player::SLOT_LEGGINGS;
    }
    if qm_ends_with(nm, "_boots") {
        return player::SLOT_BOOTS;
    }
    return -1;
}

fn can_place_in_armor_slot(inv_idx: i64, item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return true; }
    let slot = armor_slot_for_item(item_id);
    return slot >= 0 && slot == inv_idx;
}

fn merge_into_slot(dst: item::ItemStack&, src: item::ItemStack&) -> bool {
    if item::is_empty(src) || item::is_empty(dst) || dst.item_id != src.item_id
        || dst.durability != src.durability || dst.potion_id != src.potion_id { return false; }
    let max_st = item::props(src.item_id).max_stack as i32;
    let space = max_st - dst.count;
    if space <= 0 { return false; }
    let mv = if src.count < space { src.count as i32 } else { space };
    dst.count += mv as u8;
    if mv >= src.count {
        src = item::empty_stack();
    } else {
        src.count -= mv as u8;
    }
    return true;
}

fn place_into_empty_slot(dst: item::ItemStack&, src: item::ItemStack&) -> bool {
    if item::is_empty(src) || !item::is_empty(dst) { return false; }
    let max_st = item::props(src.item_id).max_stack as i32;
    let mv = if src.count < max_st { src.count as i32 } else { max_st };
    if mv <= 0 { return false; }
    dst = item::ItemStack { item_id: src.item_id, count: mv as u8, durability: src.durability, potion_id: src.potion_id };
    if mv >= src.count {
        src = item::empty_stack();
    } else {
        src.count -= mv as u8;
    }
    return true;
}

fn quick_move_stack_pass(p: player::Player&, src: item::ItemStack&, lo: i64, hi_excl: i64, reverse: bool) -> bool {
    var moved = false;
    if reverse {
        var di = hi_excl - 1;
        while di >= lo && !item::is_empty(src) {
            if merge_into_slot(p.inventory[di], src) { moved = true; }
            di--;
        }
    } else {
        var di = lo;
        while di < hi_excl && !item::is_empty(src) {
            if merge_into_slot(p.inventory[di], src) { moved = true; }
            di++;
        }
    }
    return moved;
}

fn quick_move_empty_pass(p: player::Player&, src: item::ItemStack&, lo: i64, hi_excl: i64, reverse: bool) -> bool {
    var moved = false;
    if reverse {
        var di = hi_excl - 1;
        while di >= lo && !item::is_empty(src) {
            if place_into_empty_slot(p.inventory[di], src) { moved = true; }
            di--;
        }
    } else {
        var di = lo;
        while di < hi_excl && !item::is_empty(src) {
            if place_into_empty_slot(p.inventory[di], src) { moved = true; }
            di++;
        }
    }
    return moved;
}

fn quick_move_into_inv_range(p: player::Player&, src: item::ItemStack&, lo: i64, hi_excl: i64, reverse: bool) -> bool {
    let m1 = quick_move_stack_pass(p, src, lo, hi_excl, reverse);
    let m2 = quick_move_empty_pass(p, src, lo, hi_excl, reverse);
    return m1 || m2;
}

// Vanilla order for armor, offhand, crafting grid, furnace input/fuel, and enchanting slots:
// main inventory (inv[9..35]) forward, then hotbar (inv[0..8]) forward (stacking first, then empty).
fn quick_move_to_player_inv_main_first(p: player::Player&, src: item::ItemStack&) -> bool {
    let m1 = quick_move_stack_pass(p, src, player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
    let m2 = quick_move_stack_pass(p, src, 0, player::HOTBAR_SIZE, false);
    let m3 = quick_move_empty_pass(p, src, player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, false);
    let m4 = quick_move_empty_pass(p, src, 0, player::HOTBAR_SIZE, false);
    return m1 || m2 || m3 || m4;
}

// Vanilla order for crafting output, chest, and furnace output:
// hotbar reversed (inv[8..0]), then main inventory reversed (inv[35..9]) (stacking first, then empty).
fn quick_move_to_player_inv_hotbar_rev(p: player::Player&, src: item::ItemStack&) -> bool {
    let m1 = quick_move_stack_pass(p, src, 0, player::HOTBAR_SIZE, true);
    let m2 = quick_move_stack_pass(p, src, player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, true);
    let m3 = quick_move_empty_pass(p, src, 0, player::HOTBAR_SIZE, true);
    let m4 = quick_move_empty_pass(p, src, player::HOTBAR_SIZE, player::MAIN_INVENTORY_SIZE, true);
    return m1 || m2 || m3 || m4;
}

fn can_fit_all_in_player_inv(p: player::Player&, stack: item::ItemStack) -> bool {
    if item::is_empty(stack) { return true; }
    let max_st = item::props(stack.item_id).max_stack as i32;
    var need: i32 = stack.count;
    for i in player::MAIN_INVENTORY_SIZE {
        let cur = p.inventory[i];
        if item::is_empty(cur) {
            need -= max_st;
        } else if cur.item_id == stack.item_id && cur.durability == stack.durability && cur.potion_id == stack.potion_id && cur.count < max_st {
            need -= max_st - cur.count;
        }
        if need <= 0 { return true; }
    }
    return false;
}

fn quick_move_to_chest(chest: container::ChestData&, src: item::ItemStack&) -> bool {
    var moved = false;
    for ci in CHEST_SLOT_COUNT {
        if item::is_empty(src) { break; }
        if merge_into_slot(chest.slots[ci], src) { moved = true; }
    }
    for ci in CHEST_SLOT_COUNT {
        if item::is_empty(src) { break; }
        if place_into_empty_slot(chest.slots[ci], src) { moved = true; }
    }
    return moved;
}

fn quick_move_to_craft_grid(c: JavaConn&, grid_cnt: i64, src: item::ItemStack&) -> bool {
    var moved = false;
    for gi in grid_cnt {
        if item::is_empty(src) { break; }
        if merge_into_slot(c.craft_grid[gi], src) { moved = true; }
    }
    for gi in grid_cnt {
        if item::is_empty(src) { break; }
        if place_into_empty_slot(c.craft_grid[gi], src) { moved = true; }
    }
    return moved;
}

fn sync_player_inv_and_cursor(c: JavaConn&, p: player::Player&) {
    sync_hotbar(c, p);
    g_jqm_cursor_pkt.clear();
    let preview = crafting::preview_stacks(c.craft_grid[..4], 2, 2);
    java_packets::encode_set_container_slot_stack(g_jqm_cursor_pkt, 0, c.state_id, 0, preview);
    for gi in 4 {
        java_packets::encode_set_container_slot_stack(g_jqm_cursor_pkt, 0, c.state_id, (gi + 1) as i16, c.craft_grid[gi]);
    }
    java_packets::encode_set_cursor_item(g_jqm_cursor_pkt, c.cursor);
    send_conn(c, g_jqm_cursor_pkt);
}

fn sync_open_window_player_inv(
    c:            JavaConn&,
    win_id:       i32,
    main_start:   i16,
    hotbar_start: i16,
    p:            player::Player&,
) {
    g_jqm_win_pkt.clear();
    for i in CHEST_SLOT_COUNT {
        java_packets::encode_set_container_slot_stack(g_jqm_win_pkt, win_id, c.state_id, main_start + (i as i16), p.inventory[player::HOTBAR_SIZE + i]);
    }
    for i in player::HOTBAR_SIZE {
        java_packets::encode_set_container_slot_stack(g_jqm_win_pkt, win_id, c.state_id, hotbar_start + (i as i16), p.inventory[i]);
    }
    java_packets::encode_set_cursor_item(g_jqm_win_pkt, c.cursor);
    send_conn(c, g_jqm_win_pkt);
    sync_hotbar(c, p);
}

// Mode 6 (PICKUP_ALL / double-click): gather matching stacks from player inventory onto cursor up to max_stack.
// Vanilla Java 26.3 AbstractContainerMenu.doClick(PICKUP_ALL, button=0) scans ascending menu-slot order:
// main inventory (inv[9..35]) before hotbar (inv[0..8]), partial stacks (pass 0) before full stacks (pass 1).
fn apply_double_click_player_inv(c: JavaConn&, p: player::Player&) {
    if item::is_empty(c.cursor) { return; }
    let max_st = item::props(c.cursor.item_id).max_stack as i32;
    if c.cursor.count >= max_st { return; }
    let main_cnt: i64 = player::MAIN_INVENTORY_SIZE - player::HOTBAR_SIZE;
    for pass in 2 {
        for off in player::MAIN_INVENTORY_SIZE {
            if c.cursor.count >= max_st { return; }
            let i: i64 = if off < main_cnt { player::HOTBAR_SIZE + off } else { off - main_cnt };
            let st = p.inventory[i];
            if item::is_empty(st) || st.item_id != c.cursor.item_id || st.durability != c.cursor.durability || st.potion_id != c.cursor.potion_id { continue; }
            if pass == 0 && st.count >= max_st { continue; }
            let _ = merge_into_slot(c.cursor, p.inventory[i]);
        }
    }
}

// Vanilla Java 26.3 BrewingStandMenu.PotionSlot.mayPlaceItem predicate.
fn is_brewing_bottle_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    let nm = item::props(item_id).name;
    return nm == "minecraft:potion"
        || nm == "minecraft:splash_potion"
        || nm == "minecraft:lingering_potion"
        || nm == "minecraft:glass_bottle";
}

// Vanilla Java 26.3 BrewingStandMenu.FuelSlot.mayPlaceItem predicate.
fn is_brewing_fuel_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    return item::props(item_id).name == "minecraft:blaze_powder";
}

// Vanilla Java 26.3 BrewingStandMenu.IngredientsSlot predicate.
fn is_brewing_ingredient_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    let nm = item::props(item_id).name;
    return nm == "minecraft:nether_wart"
        || nm == "minecraft:redstone"
        || nm == "minecraft:glowstone_dust"
        || nm == "minecraft:fermented_spider_eye"
        || nm == "minecraft:gunpowder"
        || nm == "minecraft:dragon_breath"
        || nm == "minecraft:sugar"
        || nm == "minecraft:blaze_powder"
        || nm == "minecraft:glistering_melon_slice"
        || nm == "minecraft:ghast_tear"
        || nm == "minecraft:magma_cream"
        || nm == "minecraft:golden_carrot"
        || nm == "minecraft:pufferfish"
        || nm == "minecraft:spider_eye"
        || nm == "minecraft:rabbit_foot"
        || nm == "minecraft:phantom_membrane"
        || nm == "minecraft:turtle_helmet"
        || nm == "minecraft:stone"
        || nm == "minecraft:slime_block"
        || nm == "minecraft:cobweb"
        || nm == "minecraft:breeze_rod";
}

// Map an occupied bottle ItemStack into a container::PotionSlot for brewing_bottle_mask()
// while preserving real potion_id (kind, extended, amplified) when present.
fn potion_slot_from_item(stack: item::ItemStack) -> container::PotionSlot {
    if item::is_empty(stack) { return container::PotionSlot {}; }
    let nm = item::props(stack.item_id).name;
    if nm == "minecraft:glass_bottle" {
        return container::PotionSlot { kind: container::PotionKind.GlassBottle };
    }
    let is_splash = nm == "minecraft:splash_potion";
    let is_lingering = nm == "minecraft:lingering_potion";
    let is_potion = nm == "minecraft:potion" || is_splash || is_lingering;
    if !is_potion {
        return container::PotionSlot {};
    }
    if stack.potion_id >= 0 && stack.potion_id < container::POTION_REGISTRY_COUNT {
        var ps = container::potion_slot_from_protocol_id(stack.potion_id);
        if ps.kind != container::PotionKind.Empty {
            ps.is_splash = is_splash;
            ps.is_lingering = is_lingering;
            return ps;
        }
    }
    // Untagged potion (potion_id < 0): fall back to non-Empty Water so brewing_bottle_mask() stays accurate.
    return container::PotionSlot {
        kind:         container::PotionKind.Water,
        is_splash:    is_splash,
        is_lingering: is_lingering,
    };
}

// Resolve canonical Java 26.3 minecraft:brewing_stand[has_bottle_0=...,has_bottle_1=...,has_bottle_2=...]
// block state ID from container::brewing_bottle_mask() bitmask (bit 0..2), or -1 if unavailable.
fn brewing_stand_state_for_mask(mask: u8) -> i32 {
    let b0 = (mask & 1) != 0;
    let b1 = (mask & 2) != 0;
    let b2 = (mask & 4) != 0;
    if b0 {
        if b1 {
            if b2 { return blocks::id_by_state_str("minecraft:brewing_stand[has_bottle_0=true,has_bottle_1=true,has_bottle_2=true]"); }
            return blocks::id_by_state_str("minecraft:brewing_stand[has_bottle_0=true,has_bottle_1=true,has_bottle_2=false]");
        }
        if b2 { return blocks::id_by_state_str("minecraft:brewing_stand[has_bottle_0=true,has_bottle_1=false,has_bottle_2=true]"); }
        return blocks::id_by_state_str("minecraft:brewing_stand[has_bottle_0=true,has_bottle_1=false,has_bottle_2=false]");
    }
    if b1 {
        if b2 { return blocks::id_by_state_str("minecraft:brewing_stand[has_bottle_0=false,has_bottle_1=true,has_bottle_2=true]"); }
        return blocks::id_by_state_str("minecraft:brewing_stand[has_bottle_0=false,has_bottle_1=true,has_bottle_2=false]");
    }
    if b2 { return blocks::id_by_state_str("minecraft:brewing_stand[has_bottle_0=false,has_bottle_1=false,has_bottle_2=true]"); }
    return blocks::id_by_state_str("minecraft:brewing_stand[has_bottle_0=false,has_bottle_1=false,has_bottle_2=false]");
}
