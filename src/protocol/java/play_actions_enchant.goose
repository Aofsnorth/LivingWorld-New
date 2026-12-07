// Java Edition Play-state Enchanting Table seed table, offer generation, and button click handler.
namespace java_proto;

import std;
import gameplay.item;
import gameplay.enchant;
import gameplay.experience;
import world.world;
import entity.player;
import protocol.codec;
import protocol.java_packets;
import protocol.java.types;
import protocol.java.transport;
import protocol.java.play_actions_quickmove;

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
// Sized >= 300 (512 slots) so 300-player sessions never wrap/evict active enchantment seeds (VP-PF03).
const MAX_ENCHANT_SEEDS: i64 = 512;

struct PlayerEnchantSeed {
    entity_id: i32  = 0,
    seed:      i32  = 0,
    active:    bool = false,
}

var g_player_enchant_seeds: PlayerEnchantSeed[MAX_ENCHANT_SEEDS] = [PlayerEnchantSeed {}; MAX_ENCHANT_SEEDS];
var g_enchant_seed_cursor:  i64                                  = 0;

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
    g_enchant_seed_cursor = (idx + 1) % MAX_ENCHANT_SEEDS;
    if idx >= 0 && idx < MAX_ENCHANT_SEEDS {
        g_player_enchant_seeds[idx] = PlayerEnchantSeed { entity_id: entity_id, seed: normalized, active: true };
    }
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

fn handle_container_btn_click(
    c:       JavaConn&,
    payload: const u8[:],
    w:       world::World&,
    pmgr:    player::Manager&,
) {
    let win_id, n1, ok1 = codec::read_i32(payload, 0);
    let btn_id, _, ok2 = codec::read_i32(payload, n1);
    if ok1 && ok2 && c.open_window_id > 0 && win_id == c.open_window_id && c.open_window_type == MENU_TYPE_ENCHANTMENT && btn_id >= 0 && btn_id < 3 {
        let pidx = c.player_idx;
        if pidx < 0 || pidx >= pmgr.players.len { return; }
        let p .= pmgr.players[pidx];
        if !p.alive || p.health <= 0.0 || p.gamemode == GM_SPECTATOR { return; }
        if c.open_dim != p.dim { return; }
        let cost_lvl = c.enchant_costs[btn_id];
        let lapis_need = (btn_id + 1) as u8;
        let lapis_id = item::id_by_name("minecraft:lapis_lazuli");
        let is_creative = p.gamemode == GM_CREATIVE;
        let has_item = !item::is_empty(c.enchant_slots[0]) && c.enchant_slots[0].count == 1;
        let has_xp = is_creative || p.xp_state.level >= cost_lvl;
        let has_lapis = is_creative
            || (lapis_id != item::ITEM_AIR
                && !item::is_empty(c.enchant_slots[1])
                && c.enchant_slots[1].item_id == lapis_id
                && c.enchant_slots[1].count >= lapis_need);
        if has_item && cost_lvl > 0 && has_xp && has_lapis {
            if !is_creative {
                p.xp_state = experience::add_levels(p.xp_state, -(btn_id + 1));
                if c.enchant_slots[1].count <= lapis_need {
                    c.enchant_slots[1] = item::empty_stack();
                } else {
                    c.enchant_slots[1].count -= lapis_need;
                }
            }
            let book_id = item::id_by_name("minecraft:book");
            let ench_book_id = item::id_by_name("minecraft:enchanted_book");
            if book_id != item::ITEM_AIR && ench_book_id != item::ITEM_AIR && c.enchant_slots[0].item_id == book_id {
                c.enchant_slots[0].item_id = ench_book_id;
            }
            let _ = reroll_player_enchantment_seed(c.entity_id, w);
            c.state_id++;
            var epkt: u8[>..] = [];
            let xs = p.xp_state;
            java_packets::encode_set_experience(epkt, xs.progress, xs.level, xs.total_xp);
            java_packets::encode_set_container_slot(epkt, win_id, c.state_id, 0, c.enchant_slots[0].item_id, c.enchant_slots[0].count);
            java_packets::encode_set_container_slot(epkt, win_id, c.state_id, 1, c.enchant_slots[1].item_id, c.enchant_slots[1].count);
            send_conn(c, epkt);
            refresh_enchant_offers(c, w);
        }
    }
}
