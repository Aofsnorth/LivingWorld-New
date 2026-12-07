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

// Translates internal 1-based `enchant::ENCH_*` IDs (1..43) to canonical 0-based Java 26.3
// (Protocol 777) `minecraft:enchantment` synchronized registry ordinals (0..42), or -1 if none.
fn enchant_id_to_java_protocol_ordinal(ench_id: u8) -> i16 {
    return match ench_id {
        enchant::ENCH_AQUA_AFFINITY => 0,
        enchant::ENCH_BANE_OF_ARTHROPODS => 1,
        enchant::ENCH_BINDING_CURSE => 2,
        enchant::ENCH_BLAST_PROTECTION => 3,
        enchant::ENCH_BREACH => 4,
        enchant::ENCH_CHANNELING => 5,
        enchant::ENCH_DENSITY => 6,
        enchant::ENCH_DEPTH_STRIDER => 7,
        enchant::ENCH_EFFICIENCY => 8,
        enchant::ENCH_FEATHER_FALLING => 9,
        enchant::ENCH_FIRE_ASPECT => 10,
        enchant::ENCH_FIRE_PROTECTION => 11,
        enchant::ENCH_FLAME => 12,
        enchant::ENCH_FORTUNE => 13,
        enchant::ENCH_FROST_WALKER => 14,
        enchant::ENCH_IMPALING => 15,
        enchant::ENCH_INFINITY => 16,
        enchant::ENCH_KNOCKBACK => 17,
        enchant::ENCH_LOOTING => 18,
        enchant::ENCH_LOYALTY => 19,
        enchant::ENCH_LUCK_OF_THE_SEA => 20,
        enchant::ENCH_LUNGE => 21,
        enchant::ENCH_LURE => 22,
        enchant::ENCH_MENDING => 23,
        enchant::ENCH_MULTISHOT => 24,
        enchant::ENCH_PIERCING => 25,
        enchant::ENCH_POWER => 26,
        enchant::ENCH_PROJECTILE_PROTECTION => 27,
        enchant::ENCH_PROTECTION => 28,
        enchant::ENCH_PUNCH => 29,
        enchant::ENCH_QUICK_CHARGE => 30,
        enchant::ENCH_RESPIRATION => 31,
        enchant::ENCH_RIPTIDE => 32,
        enchant::ENCH_SHARPNESS => 33,
        enchant::ENCH_SILK_TOUCH => 34,
        enchant::ENCH_SMITE => 35,
        enchant::ENCH_SOUL_SPEED => 36,
        enchant::ENCH_SWEEPING_EDGE => 37,
        enchant::ENCH_SWIFT_SNEAK => 38,
        enchant::ENCH_THORNS => 39,
        enchant::ENCH_UNBREAKING => 40,
        enchant::ENCH_VANISHING_CURSE => 41,
        enchant::ENCH_WIND_BURST => 42,
        _ => ENCHANT_CLUE_NONE,
    };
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
            let rolled = enchant::select_enchantments_java(
                seed as i64,
                t as i32,
                costs[t],
                c.enchant_slots[0].item_id,
            );
            if rolled.entries.len == 0 {
                c.enchant_ids[t] = 0;
                c.enchant_lvls[t] = 0;
                java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_CLUE_ID_BASE + (t as i16), ENCHANT_CLUE_NONE);
                java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_CLUE_LVL_BASE + (t as i16), ENCHANT_CLUE_NONE);
            } else {
                let clue = rolled.entries[0];
                let wire_clue_id = enchant_id_to_java_protocol_ordinal(clue.id);
                if wire_clue_id < 0 || clue.level == 0 {
                    c.enchant_ids[t] = 0;
                    c.enchant_lvls[t] = 0;
                    java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_CLUE_ID_BASE + (t as i16), ENCHANT_CLUE_NONE);
                    java_packets::encode_set_container_data(pkt, wid, ENCHANT_PROP_CLUE_LVL_BASE + (t as i16), ENCHANT_CLUE_NONE);
                } else {
                    c.enchant_ids[t] = clue.id;
                    c.enchant_lvls[t] = clue.level;
                    java_packets::encode_set_container_data(
                        pkt,
                        wid,
                        ENCHANT_PROP_CLUE_ID_BASE + (t as i16),
                        wire_clue_id,
                    );
                    java_packets::encode_set_container_data(
                        pkt,
                        wid,
                        ENCHANT_PROP_CLUE_LVL_BASE + (t as i16),
                        clue.level as i16,
                    );
                }
            }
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
