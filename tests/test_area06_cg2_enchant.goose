// CG2 Enchanting Table Java 26.3 LCG, enchantability, and Java protocol slot/seed wiring tests.

import std;
import binary;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.enchant;
import lw.gameplay.experience;
import lw.world.world;
import lw.entity.player;
import lw.protocol.codec;
import lw.protocol.java_packets;
import lw.protocol.java;

struct DecodedEnchantProps {
    seen:  bool[10] = [false; 10],
    vals:  i16[10]  = [0; 10],
    count: i32      = 0,
}

fn decode_enchant_container_data(buf: const u8[:], expected_wid: i32) -> DecodedEnchantProps {
    var out = DecodedEnchantProps {};
    var pos: i64 = 0;
    while pos < buf.len {
        let plen, vn, ok_len = codec::read_i32(buf, pos);
        assert(ok_len && plen > 0);
        let body_start = pos + vn;
        let body_end = body_start + plen;
        assert(body_end <= buf.len);
        let pid, pvn, ok_pid = codec::read_i32(buf, body_start);
        assert(ok_pid);
        if pid == java_packets::CB_PLAY_SET_DATA {
            let wid, wvn, ok_wid = codec::read_i32(buf, body_start + pvn);
            assert(ok_wid && wid == expected_wid);
            let off = body_start + pvn + wvn;
            assert(off + 4 <= body_end);
            let prop = binary::read_i16be(buf, off);
            let val = binary::read_i16be(buf, off + 2);
            if prop >= 0 && prop < 10 {
                out.seen[prop as i64] = true;
                out.vals[prop as i64] = val;
                out.count++;
            }
        }
        pos = body_end;
    }
    return out;
}

fn test_lcg_and_enchantability() {
    var r1 = enchant::java_random_from_seed(12345);
    var r2 = enchant::java_random_from_seed(12345);
    for _ in 16 {
        assert(enchant::java_random_next_int(r1, 100) == enchant::java_random_next_int(r2, 100));
    }

    // Power-of-2 and non-power-of-2 bounds stay strictly in [0, bound).
    var r3 = enchant::java_random_from_seed(987654321);
    for _ in 32 {
        let a = enchant::java_random_next_int(r3, 8);
        let b = enchant::java_random_next_int(r3, 16);
        let c = enchant::java_random_next_int(r3, 15);
        assert(a >= 0 && a < 8);
        assert(b >= 0 && b < 16);
        assert(c >= 0 && c < 15);
    }

    assert(enchant::item_enchantability(item::ITEM_DIAMOND_PICKAXE) == 10);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:golden_helmet")) == 25);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:golden_sword")) == 22);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:netherite_sword")) == 15);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:iron_pickaxe")) == 14);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:iron_chestplate")) == 9);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:mace")) == 15);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:book")) == 1);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:lapis_lazuli")) == 0);
    assert(enchant::item_enchantability(item::ITEM_STONE) == 0);

    // Bookshelf clamping (<0 -> 0, >15 -> 15) and non-enchantable zero costs.
    let c_neg = enchant::enchant_table_costs_java(12345, -5, item::ITEM_DIAMOND_PICKAXE);
    let c_zero = enchant::enchant_table_costs_java(12345, 0, item::ITEM_DIAMOND_PICKAXE);
    for i in 3 { assert(c_neg[i] == c_zero[i]); }
    assert(c_zero[0] >= 1 && c_zero[2] <= 8);

    let c15 = enchant::enchant_table_costs_java(12345, 15, item::ITEM_DIAMOND_PICKAXE);
    let c25 = enchant::enchant_table_costs_java(12345, 25, item::ITEM_DIAMOND_PICKAXE);
    for i in 3 { assert(c15[i] == c25[i]); }
    assert(c15[0] >= 1 && c15[1] >= 1 && c15[2] == 30);

    let c_stone = enchant::enchant_table_costs_java(12345, 15, item::ITEM_STONE);
    assert(c_stone[0] == 0 && c_stone[1] == 0 && c_stone[2] == 0);
}

fn test_protocol_enchant_offers_and_seed() {
    java_proto::clear_player_enchantment_seeds();
    var w = world::World {};
    w.rng_state = rng { 4242 };

    var conn = java_proto::JavaConn {};
    conn.fd = -1;
    conn.entity_id = 101;
    conn.open_window_id = 7;
    conn.open_window_type = java_proto::MENU_TYPE_ENCHANTMENT;
    conn.enchant_bookshelves = 15;

    // Explicit seed persists across repeated refreshes and matches wire property 3.
    java_proto::set_player_enchantment_seed(101, 12345);
    java_proto::set_player_enchantment_seed(102, 54321);
    assert(java_proto::get_or_init_enchantment_seed(101, w) == 12345);
    assert(java_proto::get_or_init_enchantment_seed(102, w) == 54321);

    // 1. Empty slot 0: costs=0, seed=12345, clues=-1.
    var pkt: u8[>..] = [];
    conn.enchant_slots[0] = item::empty_stack();
    java_proto::encode_refresh_enchant_offers(conn, w, pkt);
    let p_empty = decode_enchant_container_data(pkt, 7);
    for i in 10 { assert(p_empty.seen[i]); }
    assert(p_empty.vals[0] == 0 && p_empty.vals[1] == 0 && p_empty.vals[2] == 0);
    assert(p_empty.vals[3] == 12345);
    for i in 4..10 { assert(p_empty.vals[i] == java_proto::ENCHANT_CLUE_NONE); }

    // 2. Diamond pickaxe with 15 bookshelves: wire costs must match enchant_table_costs_java verbatim.
    let expected_15 = enchant::enchant_table_costs_java(12345, 15, item::ITEM_DIAMOND_PICKAXE);
    conn.enchant_slots[0] = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1 };
    pkt.clear();
    java_proto::encode_refresh_enchant_offers(conn, w, pkt);
    let p_pick15 = decode_enchant_container_data(pkt, 7);
    for i in 10 { assert(p_pick15.seen[i]); }
    for t in 3 {
        assert(conn.enchant_costs[t] == expected_15[t]);
        assert(p_pick15.vals[t] == (expected_15[t] as i16));
        assert(p_pick15.vals[4 + t] > 0);
        assert(p_pick15.vals[7 + t] > 0);
    }
    assert(p_pick15.vals[3] == 12345);

    // 3. Re-placing the same item without enchanting keeps the exact same seed, costs, and clues.
    pkt.clear();
    java_proto::encode_refresh_enchant_offers(conn, w, pkt);
    let p_repeat = decode_enchant_container_data(pkt, 7);
    for i in 10 { assert(p_repeat.vals[i] == p_pick15.vals[i]); }

    // 4. Bookshelf count 0 produces lower exact Java 26.3 costs for the same seed.
    let expected_0 = enchant::enchant_table_costs_java(12345, 0, item::ITEM_DIAMOND_PICKAXE);
    conn.enchant_bookshelves = 0;
    pkt.clear();
    java_proto::encode_refresh_enchant_offers(conn, w, pkt);
    let p_pick0 = decode_enchant_container_data(pkt, 7);
    for t in 3 {
        assert(conn.enchant_costs[t] == expected_0[t]);
        assert(p_pick0.vals[t] == (expected_0[t] as i16));
    }
    assert(p_pick0.vals[3] == 12345);

    // 5. Non-enchantable item (stone): costs=0 and clues=-1, seed still synced.
    conn.enchant_bookshelves = 15;
    conn.enchant_slots[0] = item::ItemStack { item_id: item::ITEM_STONE, count: 1 };
    pkt.clear();
    java_proto::encode_refresh_enchant_offers(conn, w, pkt);
    let p_stone = decode_enchant_container_data(pkt, 7);
    for t in 3 {
        assert(conn.enchant_costs[t] == 0);
        assert(p_stone.vals[t] == 0);
        assert(p_stone.vals[4 + t] == java_proto::ENCHANT_CLUE_NONE);
        assert(p_stone.vals[7 + t] == java_proto::ENCHANT_CLUE_NONE);
    }
    assert(p_stone.vals[3] == 12345);
}

fn test_enchant_button_click_lapis_xp_and_reroll() {
    java_proto::clear_player_enchantment_seeds();
    var w = world::World {};
    w.rng_state = rng { 7777 };
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player {
        entity_id: 201,
        gamemode:  0, // Survival
        xp_state:  experience::state_from_total_xp(1395), // Level 30
        ..
    });

    var conn = java_proto::JavaConn {};
    conn.fd = -1;
    conn.player_idx = 0;
    conn.entity_id = 201;
    conn.open_window_id = 3;
    conn.open_window_type = java_proto::MENU_TYPE_ENCHANTMENT;
    conn.enchant_bookshelves = 15;
    conn.enchant_slots[0] = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1 };

    java_proto::set_player_enchantment_seed(201, 12345);
    java_proto::refresh_enchant_offers(conn, w);
    assert(conn.enchant_costs[2] == 30);

    var btn2_payload: u8[>..] = [];
    codec::write_i32(btn2_payload, 3);
    codec::write_i32(btn2_payload, 2);

    // 1. Non-lapis item in slot 1 must be rejected in Survival.
    conn.enchant_slots[1] = item::ItemStack { item_id: item::ITEM_STONE, count: 16 };
    java_proto::handle_container_btn_click(conn, btn2_payload, w, pmgr);
    assert(pmgr.players[0].xp_state.level == 30);
    assert(conn.enchant_slots[1].count == 16);
    assert(java_proto::get_or_init_enchantment_seed(201, w) == 12345);

    // 2. Insufficient XP level must be rejected in Survival.
    let lapis_id = item::id_by_name("minecraft:lapis_lazuli");
    conn.enchant_slots[1] = item::ItemStack { item_id: lapis_id, count: 16 };
    pmgr.players[0].xp_state = experience::add_levels(experience::State {}, 10);
    java_proto::handle_container_btn_click(conn, btn2_payload, w, pmgr);
    assert(pmgr.players[0].xp_state.level == 10);
    assert(conn.enchant_slots[1].count == 16);
    assert(java_proto::get_or_init_enchantment_seed(201, w) == 12345);

    // 3. Valid Survival tier-2 enchant consumes 3 XP levels & 3 lapis, re-rolls seed, updates offers.
    pmgr.players[0].xp_state = experience::state_from_total_xp(1395); // Level 30
    java_proto::handle_container_btn_click(conn, btn2_payload, w, pmgr);
    assert(pmgr.players[0].xp_state.level == 27);
    assert(conn.enchant_slots[1].count == 13);
    let new_seed = java_proto::get_or_init_enchantment_seed(201, w);
    assert(new_seed != 12345 && new_seed > 0);
    let expected_after = enchant::enchant_table_costs_java(new_seed, 15, item::ITEM_DIAMOND_PICKAXE);
    for t in 3 {
        assert(conn.enchant_costs[t] == expected_after[t]);
    }
    var pkt_after: u8[>..] = [];
    java_proto::encode_refresh_enchant_offers(conn, w, pkt_after);
    let p_after = decode_enchant_container_data(pkt_after, 3);
    assert(p_after.seen[3] && p_after.vals[3] == ((new_seed & 0xFFFF) as! i16));
    for t in 3 {
        assert(p_after.vals[t] == (expected_after[t] as i16));
    }

    // 4. Creative mode allows enchanting with 0 XP and 0 lapis without consuming either, and still re-rolls seed.
    pmgr.players[0].gamemode = 1;
    pmgr.players[0].xp_state = experience::State {};
    conn.enchant_slots[1] = item::empty_stack();
    let seed_before_creative = new_seed;
    java_proto::handle_container_btn_click(conn, btn2_payload, w, pmgr);
    assert(pmgr.players[0].xp_state.level == 0);
    assert(item::is_empty(conn.enchant_slots[1]));
    assert(java_proto::get_or_init_enchantment_seed(201, w) != seed_before_creative);
}

fn main() {
    test_lcg_and_enchantability();
    test_protocol_enchant_offers_and_seed();
    test_enchant_button_click_lapis_xp_and_reroll();
    // W19-S04: enchant_table_prepare returns zero costs for non-enchantable items
    let non_ench = container::enchant_table_prepare(42, 15, item::ITEM_COBBLESTONE);
    assert(non_ench.slot_levels[0] == 0 && non_ench.slot_levels[1] == 0 && non_ench.slot_levels[2] == 0);
    print("[PASS] test_area06_cg2_enchant\n");
}
