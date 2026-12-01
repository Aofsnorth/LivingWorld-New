// IT4+IT5+IT6 Item Entities, XP Orbs & Consumables vanilla Java 26.3 parity unit tests.

namespace test_area07_it456_drops_food;

import std;
import lw.gameplay.item;
import lw.gameplay.experience;
import lw.entity.drops;

fn run_all() {
    // Exact Vanilla Java 26.3 float32 XP accumulation (550 points -> level 19)
    let xp550 = experience::add_points(experience::State {}, 550);
    assert(xp550.total_xp == 550);
    assert(xp550.level == 19);

    // Reconnect XP persistence preserves exact f32 (level=19, progress, total=550) without rounding to 20
    let restored550 = experience::restore_state(xp550.total_xp, xp550.level, xp550.progress);
    assert(restored550.total_xp == 550);
    assert(restored550.level == 19);
    assert(restored550.progress == xp550.progress);
    let restored_total_only = experience::restore_state(1395, 0, 0.0);
    assert(restored_total_only.level == 30 && restored_total_only.total_xp == 1395);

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
