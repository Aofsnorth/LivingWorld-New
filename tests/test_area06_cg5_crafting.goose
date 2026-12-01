// CG5 Crafting & Crafter block vanilla Java 26.3 parity unit tests.

namespace test_area06_cg5_crafting;

import std;
import lw.gameplay.item;
import lw.gameplay.crafting;

fn run_all() {
    assert(crafting::crafter_remaining_item(item::id_by_name("minecraft:milk_bucket")) == item::id_by_name("minecraft:bucket"));
    assert(crafting::crafter_remaining_item(item::id_by_name("minecraft:honey_bottle")) == item::id_by_name("minecraft:glass_bottle"));

    var c = crafting::CrafterData {};
    assert(crafting::crafter_toggle_slot(c, 0));
    assert(crafting::crafter_comparator_signal(c) == 1);
    assert(crafting::crafter_insert_one(c, item::ITEM_OAK_PLANKS));
    assert(crafting::crafter_comparator_signal(c) == 2);

    print("[PASS] test_area06_cg5_crafting\n");
}
