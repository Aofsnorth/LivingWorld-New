// CG5 Crafting & Crafter block vanilla Java 26.3 parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.crafting;

fn main() {
    assert(crafting::crafter_remaining_item(item::id_by_name("minecraft:milk_bucket")) == item::id_by_name("minecraft:bucket"));
    assert(crafting::crafter_remaining_item(item::id_by_name("minecraft:honey_bottle")) == item::id_by_name("minecraft:glass_bottle"));

    var c = crafting::CrafterData {};
    assert(crafting::crafter_toggle_slot(c, 0));
    assert(crafting::crafter_comparator_signal(c) == 1);
    assert(crafting::crafter_insert_one(c, item::ITEM_OAK_PLANKS));
    assert(crafting::crafter_comparator_signal(c) == 2);

    // W19-S04: craft_once preserves vanilla container remainders (honey_bottle -> glass_bottle)
    let hb = item::id_by_name("minecraft:honey_bottle");
    let gb = item::id_by_name("minecraft:glass_bottle");
    var hgrid: item::ItemStack[4] = [
        item::ItemStack { item_id: hb, count: 1 },
        item::ItemStack { item_id: hb, count: 1 },
        item::ItemStack { item_id: hb, count: 1 },
        item::ItemStack { item_id: hb, count: 1 },
    ];
    let hout, hok = crafting::craft_once(hgrid, 2, 2);
    assert(hok && hout.item_id == item::id_by_name("minecraft:honey_block"));
    for i in 4 {
        assert(hgrid[i].item_id == gb && hgrid[i].count == 1);
    }

    print("[PASS] test_area06_cg5_crafting\n");
}
