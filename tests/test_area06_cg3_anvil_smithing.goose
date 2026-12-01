// CG3 Anvil, Grindstone & Smithing Table vanilla Java 26.3 parity unit tests.

namespace test_area06_cg3_anvil_smithing;

import std;
import lw.gameplay.item;
import lw.gameplay.enchant;
import lw.gameplay.container;

fn run_all() {
    let sword = item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1 };
    let empty_e = enchant::EnchantSet {};

    // Pure rename with prior_work=6 (penalty 63 + 1 >= 40) must cap at 39 and succeed in Survival
    let r_ren = container::anvil_process(sword, empty_e, 6, item::empty_stack(), empty_e, 0, true, false);
    assert(r_ren.ok && !r_ren.too_expensive);
    assert(r_ren.level_cost == 39);
    assert(r_ren.result_prior_work == 6);

    let wolf = item::id_by_name("minecraft:wolf_armor");
    let scute = item::id_by_name("minecraft:armadillo_scute");
    assert(container::is_repair_material_for(wolf, scute));

    var r = rng { 42 };
    assert(!container::anvil_should_damage(true, r));

    print("[PASS] test_area06_cg3_anvil_smithing\n");
}
