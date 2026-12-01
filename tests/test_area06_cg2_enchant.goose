// CG2 Enchanting Table Java 26.3 LCG & enchantability parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.enchant;

fn main() {
    var r1 = enchant::java_random_from_seed(12345);
    var r2 = enchant::java_random_from_seed(12345);
    for _ in 16 {
        assert(enchant::java_random_next_int(r1, 100) == enchant::java_random_next_int(r2, 100));
    }

    assert(enchant::item_enchantability(item::ITEM_DIAMOND_PICKAXE) == 10);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:golden_helmet")) == 25);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:netherite_sword")) == 15);
    assert(enchant::item_enchantability(item::ITEM_STONE) == 0);

    let c15 = enchant::enchant_table_costs_java(12345, 15, item::ITEM_DIAMOND_PICKAXE);
    assert(c15[0] >= 1 && c15[1] >= 1 && c15[2] == 30);

    let c_stone = enchant::enchant_table_costs_java(12345, 15, item::ITEM_STONE);
    assert(c_stone[0] == 0 && c_stone[1] == 0 && c_stone[2] == 0);

    print("[PASS] test_area06_cg2_enchant\n");
}
