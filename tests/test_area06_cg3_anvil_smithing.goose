// CG3 Anvil, Grindstone & Smithing Table vanilla Java 26.3 parity unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.enchant;
import lw.gameplay.container;

fn main() {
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

    // W19-S04: grindstone keeps enchanted_book when a curse remains; netherite upgrade supports diamond_spear
    let ebk = item::id_by_name("minecraft:enchanted_book");
    var cursed_bk_ench = enchant::EnchantSet {};
    let _ = enchant::set_enchant(cursed_bk_ench, enchant::ENCH_SHARPNESS, 2);
    let _ = enchant::set_enchant(cursed_bk_ench, enchant::ENCH_BINDING_CURSE, 1);
    let gs = container::grindstone_process(item::ItemStack { item_id: ebk, count: 1 }, cursed_bk_ench, item::empty_stack(), empty_e, r);
    assert(gs.ok && gs.output.item_id == ebk);
    assert(enchant::has_enchant(gs.enchants, enchant::ENCH_BINDING_CURSE));
    assert(!enchant::has_enchant(gs.enchants, enchant::ENCH_SHARPNESS));
    let d_spear = item::id_by_name("minecraft:diamond_spear");
    let n_spear = item::id_by_name("minecraft:netherite_spear");
    if d_spear != item::ITEM_AIR && n_spear != item::ITEM_AIR {
        assert(container::netherite_upgrade_target(d_spear) == n_spear);
    }

    print("[PASS] test_area06_cg3_anvil_smithing\n");
}
