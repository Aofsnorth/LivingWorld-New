// CG9+CG10 Inventory Click & Transaction Semantics vanilla Java 26.3 parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.container;
import lw.entity.player;
import lw.protocol.java;
import lw.protocol.bedrock;

fn main() {
    var dst = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 8, durability: 0 };
    var src_same = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4, durability: 0 };
    assert(java_proto::merge_into_slot(dst, src_same));
    assert(dst.count == 12 && item::is_empty(src_same));

    var tool_a = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 1, durability: 5 };
    var tool_b = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 1, durability: 10 };
    assert(!java_proto::merge_into_slot(tool_a, tool_b));

    var slot_st = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 7 };
    var cursor = item::empty_stack();
    java_proto::apply_slot_click(slot_st, cursor, 1);
    assert(cursor.count == 4 && slot_st.count == 3);

    assert(java_proto::can_place_in_armor_slot(player::SLOT_HELMET, item::ITEM_DIAMOND_HELMET));
    assert(!java_proto::can_place_in_armor_slot(player::SLOT_HELMET, item::ITEM_COBBLESTONE));

    // CG10 Bedrock armor-slot validation & durability-safe stack merging
    assert(bedrock_proto::bedrock_can_place_in_armor_slot(player::SLOT_HELMET, item::ITEM_DIAMOND_HELMET));
    assert(!bedrock_proto::bedrock_can_place_in_armor_slot(player::SLOT_HELMET, item::ITEM_COBBLESTONE));
    assert(!bedrock_proto::bedrock_can_place_in_armor_slot(player::SLOT_BOOTS, item::ITEM_DIAMOND_HELMET));
    assert(bedrock_proto::bedrock_can_place_in_armor_slot(0, item::ITEM_COBBLESTONE));

    var bs = bedrock_proto::Server {};
    bs.peers.push(bedrock_proto::BedrockPeer {});
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player {});
    let pidx: i64 = 0;
    var cstore = container::Store {};
    // Mismatched durability must NOT merge (partial count fails; full count swaps)
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4, durability: 2 };
    pmgr.players[pidx].inventory[1] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4, durability: 7 };
    assert(!bedrock_proto::move_bedrock_stacks_ext(bs, 0, pmgr, pidx, 0, 1, 2, cstore));
    assert(pmgr.players[pidx].inventory[0].count == 4 && pmgr.players[pidx].inventory[1].count == 4);
    // Matching durability merges cleanly
    pmgr.players[pidx].inventory[1].durability = 2;
    assert(bedrock_proto::move_bedrock_stacks_ext(bs, 0, pmgr, pidx, 0, 1, 3, cstore));
    assert(pmgr.players[pidx].inventory[0].count == 1 && pmgr.players[pidx].inventory[1].count == 7);
    // Armor slot rejects non-armor items and accepts matching helmet
    assert(!bedrock_proto::move_bedrock_stacks_ext(bs, 0, pmgr, pidx, 0, player::SLOT_HELMET, 1, cstore));
    pmgr.players[pidx].inventory[2] = item::ItemStack { item_id: item::ITEM_DIAMOND_HELMET, count: 1, durability: 0 };
    assert(bedrock_proto::move_bedrock_stacks_ext(bs, 0, pmgr, pidx, 2, player::SLOT_HELMET, 1, cstore));
    assert(pmgr.players[pidx].inventory[player::SLOT_HELMET].item_id == item::ITEM_DIAMOND_HELMET);

    // W19-S04: mob skulls & heads are equippable in SLOT_HELMET
    let sk = item::id_by_name("minecraft:skeleton_skull");
    let ch = item::id_by_name("minecraft:creeper_head");
    assert(java_proto::armor_slot_for_item(sk) == player::SLOT_HELMET);
    assert(java_proto::armor_slot_for_item(ch) == player::SLOT_HELMET);
    assert(java_proto::can_place_in_armor_slot(player::SLOT_HELMET, sk));

    print("[PASS] test_area06_cg910_inv_clicks\n");
}
