// IT4+IT5+IT6 Item Entities, XP Orbs & Consumables vanilla Java 26.3 parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.experience;
import lw.entity.drops;

fn main() {
    // Exact Vanilla Java 26.3 float32 XP accumulation (550 points -> level 19)
    let xp550 = experience::add_points(experience::State {}, 550);
    assert(xp550.total_xp == 550);
    assert(xp550.level == 19);

    var ds = drops::Store {};
    let _ = drops::spawn_xp(ds, 5, 1.0, 64.0, 1.0);
    let _ = drops::spawn_xp(ds, 7, 1.1, 64.0, 1.0);
    drops::merge_nearby_orbs(ds);
    assert(drops::active_orb_count(ds) == 1);
    assert(ds.orbs[0].experience == 12);

    assert(item::food_eat_ticks(item::id_by_name("minecraft:dried_kelp")) == 16);
    assert(item::food_eat_ticks(item::ITEM_COOKED_BEEF) == 32);
    assert(item::food_eat_ticks(item::id_by_name("minecraft:honey_bottle")) == 40);
    assert(item::is_cure_all_consumable(item::id_by_name("minecraft:milk_bucket")));
    assert(item::is_cure_poison_consumable(item::id_by_name("minecraft:honey_bottle")));

    print("[PASS] test_area07_it456_drops_food\n");
}
