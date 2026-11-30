// CG9+CG10 Inventory Click & Transaction Semantics vanilla Java 26.3 parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.protocol.java;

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

    assert(java_proto::can_place_in_armor_slot(39, item::ITEM_DIAMOND_HELMET));
    assert(!java_proto::can_place_in_armor_slot(39, item::ITEM_COBBLESTONE));

    print("[PASS] test_area06_cg910_inv_clicks\n");
}
