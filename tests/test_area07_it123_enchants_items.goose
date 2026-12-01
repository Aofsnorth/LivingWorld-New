// IT1+IT2+IT3 Enchantment Effects, Durability, Tools, Armor & Attributes regression tests.
// Verified against official Minecraft Java Edition 26.3 data & live paired oracle difftest.

namespace test_area07_it123_enchants_items;

import std;
import lw.gameplay.item;
import lw.gameplay.enchant;

fn approx_eq(a: f64, b: f64, eps: f64) -> bool {
    let d = a - b;
    return d >= -eps && d <= eps;
}

fn test_it1_enchantment_effects() {
    // All 43 Java 26.3 enchantments registered
    assert(enchant::count() == 43);
    assert(enchant::max_level(enchant::ENCH_DENSITY) == 5);
    assert(enchant::max_level(enchant::ENCH_BREACH) == 4);
    assert(enchant::max_level(enchant::ENCH_LUNGE) == 3);
    assert(enchant::max_level(enchant::ENCH_WIND_BURST) == 3);

    // Core IT1 formulas (Java 26.3 data/minecraft/enchantment/*.json)
    assert(approx_eq(enchant::density_bonus(5, 10.0), 25.0, 0.0001));
    assert(approx_eq(enchant::density_bonus(0, 10.0), 0.0, 0.0001));
    assert(approx_eq(enchant::density_bonus(3, 0.0), 0.0, 0.0001));
    assert(approx_eq(enchant::breach_armor_reduction(4), 0.6, 0.0001));
    assert(approx_eq(enchant::breach_armor_reduction(10), 1.0, 0.0001));
    assert(approx_eq(enchant::sweeping_edge_ratio(1), 0.5, 0.0001));
    assert(approx_eq(enchant::sweeping_edge_ratio(3), 0.75, 0.0001));
    assert(enchant::fire_aspect_burn_ticks(1) == 80);
    assert(enchant::fire_aspect_burn_ticks(2) == 160);
    assert(approx_eq(enchant::power_arrow_bonus(1), 0.5, 0.0001));
    assert(approx_eq(enchant::power_arrow_bonus(5), 1.5, 0.0001));
    assert(enchant::quick_charge_ticks(0) == 25);
    assert(enchant::quick_charge_ticks(3) == 10);
    assert(enchant::quick_charge_ticks(6) == 0);
    assert(approx_eq(enchant::swift_sneak_factor(0), 0.3, 0.0001));
    assert(approx_eq(enchant::swift_sneak_factor(3), 0.75, 0.0001));
    assert(approx_eq(enchant::thorns_proc_chance(1), 0.15, 0.0001));
    assert(approx_eq(enchant::thorns_proc_chance(3), 0.45, 0.0001));
    assert(approx_eq(enchant::impaling_bonus(5), 12.5, 0.0001));
    assert(approx_eq(enchant::lunge_impulse(3), 1.374, 0.0001));
    assert(approx_eq(enchant::lunge_exhaustion(3), 12.0, 0.0001));

    // Unbreaking damage probability (tools vs armor)
    assert(approx_eq(item::unbreaking_damage_chance(0, false), 1.0, 0.0001));
    assert(approx_eq(item::unbreaking_damage_chance(3, false), 0.25, 0.0001));
    assert(approx_eq(item::unbreaking_damage_chance(1, true), 0.8, 0.0001));
    assert(approx_eq(item::unbreaking_damage_chance(3, true), 0.7, 0.0001));

    // Applicability against official Java 26.3 #minecraft:enchantable/* tags
    let copper_spear = item::id_by_name("minecraft:copper_spear");
    let wolf_armor = item::id_by_name("minecraft:wolf_armor");
    let skeleton_skull = item::id_by_name("minecraft:skeleton_skull");
    let mace = item::id_by_name("minecraft:mace");
    let turtle_helmet = item::id_by_name("minecraft:turtle_helmet");

    assert(enchant::is_applicable_to_item(enchant::ENCH_SHARPNESS, copper_spear));
    assert(enchant::is_applicable_to_item(enchant::ENCH_SMITE, copper_spear));
    assert(enchant::is_applicable_to_item(enchant::ENCH_BANE_OF_ARTHROPODS, copper_spear));
    assert(enchant::is_applicable_to_item(enchant::ENCH_LUNGE, copper_spear));
    assert(enchant::is_applicable_to_item(enchant::ENCH_UNBREAKING, copper_spear));
    assert(!enchant::is_applicable_to_item(enchant::ENCH_SWEEPING_EDGE, copper_spear));

    // wolf_armor is damageable (64) but NOT in #minecraft:enchantable/durability or /armor
    assert(!enchant::is_applicable_to_item(enchant::ENCH_UNBREAKING, wolf_armor));
    assert(!enchant::is_applicable_to_item(enchant::ENCH_MENDING, wolf_armor));
    assert(!enchant::is_applicable_to_item(enchant::ENCH_PROTECTION, wolf_armor));
    assert(!enchant::is_applicable_to_item(enchant::ENCH_VANISHING_CURSE, wolf_armor));

    // Skulls accept Curse of Binding and Curse of Vanishing (#minecraft:skulls)
    assert(enchant::is_applicable_to_item(enchant::ENCH_BINDING_CURSE, skeleton_skull));
    assert(enchant::is_applicable_to_item(enchant::ENCH_VANISHING_CURSE, skeleton_skull));
    assert(!enchant::is_applicable_to_item(enchant::ENCH_PROTECTION, skeleton_skull));

    // Mace & turtle_helmet applicability
    assert(enchant::is_applicable_to_item(enchant::ENCH_DENSITY, mace));
    assert(enchant::is_applicable_to_item(enchant::ENCH_BREACH, mace));
    assert(enchant::is_applicable_to_item(enchant::ENCH_PROTECTION, turtle_helmet));
    assert(enchant::is_applicable_to_item(enchant::ENCH_RESPIRATION, turtle_helmet));

    // Enchantability oracle parity (copper armor=8, copper tools/spears=13, non-gear=0)
    assert(enchant::item_enchantability(item::id_by_name("minecraft:copper_helmet")) == 8);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:copper_chestplate")) == 8);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:copper_leggings")) == 8);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:copper_boots")) == 8);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:copper_pickaxe")) == 13);
    assert(enchant::item_enchantability(copper_spear) == 13);
    assert(enchant::item_enchantability(mace) == 15);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:copper_ingot")) == 0);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:stone_bricks")) == 0);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:golden_apple")) == 0);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:iron_ingot")) == 0);
    assert(enchant::item_enchantability(item::id_by_name("minecraft:netherite_ingot")) == 0);
    assert(enchant::item_enchantability(wolf_armor) == 0);
}

fn test_it2_durability_and_tools() {
    // Exact Java 26.3 max_durability caps
    assert(item::max_durability(item::id_by_name("minecraft:copper_pickaxe")) == 190);
    assert(item::max_durability(item::id_by_name("minecraft:copper_axe")) == 190);
    assert(item::max_durability(item::id_by_name("minecraft:copper_sword")) == 190);
    assert(item::max_durability(item::id_by_name("minecraft:copper_spear")) == 190);
    assert(item::max_durability(item::id_by_name("minecraft:copper_helmet")) == 121);
    assert(item::max_durability(item::id_by_name("minecraft:copper_chestplate")) == 176);
    assert(item::max_durability(item::id_by_name("minecraft:copper_leggings")) == 165);
    assert(item::max_durability(item::id_by_name("minecraft:copper_boots")) == 143);
    assert(item::max_durability(item::id_by_name("minecraft:mace")) == 500);
    assert(item::max_durability(item::id_by_name("minecraft:wolf_armor")) == 64);
    assert(item::max_durability(item::id_by_name("minecraft:brush")) == 64);
    assert(item::max_durability(item::id_by_name("minecraft:turtle_helmet")) == 275);
    assert(item::max_durability(item::id_by_name("minecraft:netherite_pickaxe")) == 2031);

    // Fire resistance (netherite_upgrade_smithing_template is NOT fire resistant in 26.3)
    assert(item::is_fire_resistant(item::id_by_name("minecraft:netherite_sword")));
    assert(item::is_fire_resistant(item::id_by_name("minecraft:netherite_spear")));
    assert(item::is_fire_resistant(item::id_by_name("minecraft:ancient_debris")));
    assert(!item::is_fire_resistant(item::id_by_name("minecraft:netherite_upgrade_smithing_template")));

    // Deterministic wear & Mending repair (2 durability per 1 XP)
    var pick = item::ItemStack {
        item_id:    item::id_by_name("minecraft:copper_pickaxe"),
        count:      1,
        durability: 0,
    };
    assert(!item::damage_tool(pick, 10));
    assert(pick.durability == 10);
    let xp_left = item::repair_with_mending(pick, 7);
    assert(pick.durability == 0);
    assert(xp_left == 2);
    assert(item::damage_tool(pick, 190));
    assert(item::is_empty(pick));
}

fn test_it3_armor_and_attributes() {
    let neth_chest = item::id_by_name("minecraft:netherite_chestplate");
    let neth_horse = item::id_by_name("minecraft:netherite_horse_armor");
    let neth_naut = item::id_by_name("minecraft:netherite_nautilus_armor");
    let dia_horse = item::id_by_name("minecraft:diamond_horse_armor");
    let wolf_armor = item::id_by_name("minecraft:wolf_armor");

    // Knockback resistance (0.1 per Netherite player/horse/nautilus armor)
    assert(approx_eq(item::armor_knockback_resistance(neth_chest), 0.1, 0.0001));
    assert(approx_eq(item::armor_knockback_resistance(neth_horse), 0.1, 0.0001));
    assert(approx_eq(item::armor_knockback_resistance(neth_naut), 0.1, 0.0001));
    assert(approx_eq(item::armor_knockback_resistance(item::ITEM_DIAMOND_CHESTPLATE), 0.0, 0.0001));

    // Player armor defense & toughness (copper & netherite)
    assert(approx_eq(item::props(item::id_by_name("minecraft:copper_helmet")).armor_points, 2.0, 0.0001));
    assert(approx_eq(item::props(item::id_by_name("minecraft:copper_chestplate")).armor_points, 4.0, 0.0001));
    assert(approx_eq(item::props(item::id_by_name("minecraft:copper_leggings")).armor_points, 3.0, 0.0001));
    assert(approx_eq(item::props(item::id_by_name("minecraft:copper_boots")).armor_points, 1.0, 0.0001));
    assert(approx_eq(item::props(neth_chest).armor_points, 8.0, 0.0001));
    assert(approx_eq(item::props(neth_chest).armor_toughness, 3.0, 0.0001));

    // Animal body-slot armor defense & toughness
    assert(approx_eq(item::animal_armor_defense(wolf_armor), 11.0, 0.0001));
    assert(approx_eq(item::animal_armor_defense(dia_horse), 11.0, 0.0001));
    assert(approx_eq(item::animal_armor_toughness(dia_horse), 2.0, 0.0001));
    assert(approx_eq(item::animal_armor_defense(neth_horse), 19.0, 0.0001));
    assert(approx_eq(item::animal_armor_toughness(neth_horse), 3.0, 0.0001));

    // Weapon attack speeds (incl. copper_axe = 0.8, iron_axe = 0.9, mace = 0.6, trident = 1.1, all 7 spears)
    assert(approx_eq(item::weapon_attack_speed(item::ITEM_DIAMOND_SWORD), 1.6, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:copper_axe")), 0.8, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::ITEM_IRON_AXE), 0.9, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::ITEM_DIAMOND_AXE), 1.0, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:mace")), 0.6, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:trident")), 1.1, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:wooden_spear")), 1.5384615, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:stone_spear")), 1.3333334, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:copper_spear")), 1.1764705, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:iron_spear")), 1.0526316, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:golden_spear")), 1.0526316, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:diamond_spear")), 0.9523810, 0.0001));
    assert(approx_eq(item::weapon_attack_speed(item::id_by_name("minecraft:netherite_spear")), 0.8695652, 0.0001));

    // Attribute modifier stacking formula
    let av = item::compute_attribute_value(10.0, 2.0, 0.5, 1.2);
    assert(approx_eq(av, 21.6, 0.0001));
}

fn run_all() {
    test_it1_enchantment_effects();
    test_it2_durability_and_tools();
    test_it3_armor_and_attributes();
    print("[PASS] test_area07_it123_enchants_items\n");
}
