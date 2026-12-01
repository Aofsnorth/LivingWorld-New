// CG6+CG7+CG8 Misc Block Entities vanilla Java 26.3 parity unit tests.

namespace test_area06_cg678_block_entities;

import std;
import lw.gameplay.item;
import lw.gameplay.container;

fn run_all() {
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

    // Persistent HopperData, DispenserData, and misc block entities in container::Store (LWC3 round-trip)
    var st = container::Store {};
    let hi = container::ensure_hopper(st, 1, 64, 2);
    st.hoppers[hi].locked = true;
    st.hoppers[hi].cooldown_ticks = 5;
    st.hoppers[hi].slots[0] = item::ItemStack { item_id: item::ITEM_IRON_INGOT, count: 12, durability: 0 };

    let di = container::ensure_dispenser(st, 3, 64, 4, true);
    let arrow_id = item::id_by_name("minecraft:arrow");
    st.dispensers[di].slots[2] = item::ItemStack { item_id: arrow_id, count: 16, durability: 0 };

    let cfi = container::ensure_campfire(st, 5, 64, 6);
    st.campfires[cfi].signal = true;
    st.campfires[cfi].items[0] = item::ItemStack { item_id: item::ITEM_COOKED_BEEF, count: 1, durability: 0 };
    st.campfires[cfi].cook_ticks[0] = 300;

    let jbi = container::ensure_jukebox(st, 7, 64, 8);
    let disc_pigstep = item::id_by_name("minecraft:music_disc_pigstep");
    st.jukeboxes[jbi].disc_item_id = disc_pigstep;

    let lci = container::ensure_lectern(st, 9, 64, 10);
    st.lecterns[lci].has_book = true;
    st.lecterns[lci].page = 4;
    st.lecterns[lci].total_pages = 15;

    let bsi = container::ensure_bookshelf(st, 11, 64, 12);
    st.bookshelves[bsi].last_interacted_slot = 3;
    st.bookshelves[bsi].slots[3] = item::ItemStack { item_id: item::id_by_name("minecraft:book"), count: 1, durability: 0 };

    let pti = container::ensure_decorated_pot(st, 13, 64, 14);
    st.pots[pti].item = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 9, durability: 0 };

    let sbi = container::ensure_shulker_box(st, 15, 64, 16, 14);
    st.shulker_boxes[sbi].slots[0] = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 42 };

    var buf: u8[>..] = [];
    container::encode_lwc3(st, buf);
    var loaded = container::Store {};
    assert(container::decode_lwc(buf, loaded));
    assert(loaded.hoppers.len == 1 && loaded.hoppers[0].locked && loaded.hoppers[0].cooldown_ticks == 5);
    assert(loaded.hoppers[0].slots[0].item_id == item::ITEM_IRON_INGOT && loaded.hoppers[0].slots[0].count == 12);
    assert(loaded.dispensers.len == 1 && loaded.dispensers[0].is_dropper);
    assert(loaded.dispensers[0].slots[2].item_id == arrow_id && loaded.dispensers[0].slots[2].count == 16);
    assert(loaded.campfires.len == 1 && loaded.campfires[0].signal && loaded.campfires[0].cook_ticks[0] == 300);
    assert(loaded.jukeboxes.len == 1 && loaded.jukeboxes[0].disc_item_id == disc_pigstep);
    assert(loaded.lecterns.len == 1 && loaded.lecterns[0].has_book && loaded.lecterns[0].page == 4);
    assert(loaded.bookshelves.len == 1 && loaded.bookshelves[0].last_interacted_slot == 3);
    assert(loaded.pots.len == 1 && loaded.pots[0].item.item_id == item::ITEM_DIAMOND && loaded.pots[0].item.count == 9);
    assert(loaded.shulker_boxes.len == 1 && loaded.shulker_boxes[0].color == 14);
    assert(loaded.shulker_boxes[0].slots[0].durability == 42);
    assert(container::remove_hopper(loaded, 1, 64, 2) && container::find_hopper(loaded, 1, 64, 2) < 0);

    print("[PASS] test_area06_cg678_block_entities\n");
}
