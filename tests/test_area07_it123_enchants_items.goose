// IT1+IT2+IT3 Enchantment Effects, Durability, Tools, Armor & Attributes unit tests.

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.gameplay.enchant;

fn main() {
    assert(enchant::density_bonus(5, 10.0) == 25.0);
    assert(enchant::breach_armor_reduction(4) == 0.6);
    assert(enchant::sweeping_edge_ratio(3) == 0.75);
    assert(enchant::fire_aspect_burn_ticks(2) == 160);
    assert(enchant::power_arrow_bonus(5) == 1.5);
    assert(enchant::quick_charge_ticks(3) == 10);
    assert(enchant::swift_sneak_factor(3) == 0.75);
    assert(enchant::impaling_bonus(5) == 12.5);

    let neth_chest = item::id_by_name("minecraft:netherite_chestplate");
    assert(item::armor_knockback_resistance(neth_chest) == 0.1);
    assert(item::armor_knockback_resistance(item::ITEM_DIAMOND_CHESTPLATE) == 0.0);
    assert(item::weapon_attack_speed(item::ITEM_DIAMOND_SWORD) == 1.6);
    assert(item::weapon_attack_speed(item::id_by_name("minecraft:mace")) == 0.6);
    let av = item::compute_attribute_value(10.0, 2.0, 0.5, 1.2);
    assert(av > 21.59 && av < 21.61);

    print("[PASS] test_area07_it123_enchants_items\n");
}
