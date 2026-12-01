// CG6+CG7+CG8 Misc Block Entities vanilla Java 26.3 parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.container;

fn main() {
    assert(!container::shulker_can_insert(item::id_by_name("minecraft:shulker_box")));
    assert(!container::shulker_can_insert(item::id_by_name("minecraft:red_shulker_box")));
    assert(container::shulker_can_insert(item::ITEM_DIAMOND));

    var slots: item::ItemStack[27] = [item::ItemStack {}; 27];
    assert(container::container_comparator_signal(slots) == 0);
    slots[0] = item::ItemStack { item_id: item::ITEM_STONE, count: 1 };
    assert(container::container_comparator_signal(slots) == 1);
    for i in 27 { slots[i] = item::ItemStack { item_id: item::ITEM_STONE, count: 64 }; }
    assert(container::container_comparator_signal(slots) == 15);

    assert(container::jukebox_disc_comparator_signal(item::id_by_name("minecraft:music_disc_13")) == 1);
    assert(container::jukebox_disc_comparator_signal(item::id_by_name("minecraft:music_disc_pigstep")) == 13);
    assert(container::lectern_comparator_signal(false, 0, 10) == 0);
    assert(container::lectern_comparator_signal(true, 0, 1) == 15);
    assert(container::lectern_comparator_signal(true, 0, 15) == 1);
    assert(container::lectern_comparator_signal(true, 14, 15) == 15);

    assert(container::composter_chance_percent(item::id_by_name("minecraft:cake")) == 100);
    assert(container::composter_chance_percent(item::id_by_name("minecraft:bread")) == 85);
    assert(container::composter_chance_percent(item::ITEM_APPLE) == 65);
    assert(container::composter_chance_percent(item::id_by_name("minecraft:wheat_seeds")) == 30);
    assert(container::cauldron_comparator_signal(true, 0) == 3);
    assert(container::cauldron_comparator_signal(false, 2) == 2);
    assert(container::chiseled_bookshelf_comparator(0) == 1);
    assert(container::chiseled_bookshelf_comparator(5) == 6);
    assert(container::decorated_pot_comparator_signal(item::ItemStack { item_id: item::ITEM_STONE, count: 64 }) == 15);

    print("[PASS] test_area06_cg678_block_entities\n");
}
