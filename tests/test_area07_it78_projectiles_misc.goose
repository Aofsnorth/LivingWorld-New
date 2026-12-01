// IT7+IT8 Projectiles, Ranged Weapons, Maps, Books & Misc Items unit tests.

namespace test_area07_it78_projectiles_misc;

import std;
import lw.gameplay.item;
import lw.entity.combat_sim;

fn run_all() {
    assert(combat_sim::bow_power_for_ticks(0) == 0.0);
    assert(combat_sim::bow_power_for_ticks(20) == 1.0);
    assert(combat_sim::bow_power_for_ticks(10) > 0.4 && combat_sim::bow_power_for_ticks(10) < 0.45);
    let lo0, hi0 = combat_sim::fishing_wait_bounds(0);
    assert(lo0 == 100 && hi0 == 600);
    let lo3, hi3 = combat_sim::fishing_wait_bounds(3);
    assert(lo3 == 20 && hi3 == 300);
    assert(combat_sim::ENDER_PEARL_TELEPORT_DAMAGE == 5.0);

    assert(item::bundle_item_weight(item::ITEM_STONE) == 1);
    assert(item::bundle_item_weight(item::id_by_name("minecraft:ender_pearl")) == 4);
    assert(item::bundle_item_weight(item::ITEM_DIAMOND_SWORD) == 64);
    assert(item::bundle_item_weight(item::id_by_name("minecraft:bundle")) == 4);
    assert(item::map_scale_blocks(0) == 128 && item::map_scale_blocks(4) == 2048);
    assert(item::written_book_can_copy(0) && item::written_book_can_copy(1) && !item::written_book_can_copy(2));

    print("[PASS] test_area07_it78_projectiles_misc\n");
}
