// Comprehensive gameplay unit tests: blocks, items, combat, XP, RBAC permissions + JSON,
// loot, drops + physics + XP orbs, anticheat engine, all 22 commands + aliases,
// crafting, containers (double-chest/blast/smoker/LWC1+LWC2), and enchanting sets.
namespace test_gameplay;

import std;
import math;
import os;
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.crafting;
import lw.gameplay.container;
import lw.gameplay.enchant;
import lw.gameplay.combat;
import lw.gameplay.experience;
import lw.gameplay.permission;
import lw.gameplay.loot;
import lw.entity.drops;
import lw.gameplay.anticheat;
import lw.command.command;
import lw.world.world;
import lw.world.weather;
import lw.entity.player;

fn run_all() {
    print("  [diag] 1 blocks_and_items");
    test_blocks_and_items();
    print("  [diag] 2 combat_math");
    test_combat_math();
    print("  [diag] 3 experience_curves");
    test_experience_curves();
    print("  [diag] 4 rbac_permissions");
    test_rbac_permissions();
    print("  [diag] 5 loot_and_drops");
    test_loot_and_drops();
    print("  [diag] 6 anticheat");
    test_anticheat();
    print("  [diag] 7 commands");
    test_commands();
    print("  [diag] 8 crafting");
    test_crafting();
    print("  [diag] 9 containers_and_furnace");
    test_containers_and_furnace();
    print("  [diag] 10 enchanting");
    test_enchanting();
    print("[PASS] test_gameplay");
}

fn contains_str(haystack: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if haystack.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= haystack.len {
        if haystack[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn test_blocks_and_items() {
    assert(blocks::id_by_name("minecraft:stone") == blocks::STONE);
    assert(blocks::id_by_name("diamond_ore") == blocks::DIAMOND_ORE);
    assert(blocks::is_solid(blocks::STONE) && !blocks::is_solid(blocks::AIR));
    assert(blocks::light_emission(blocks::TORCH) == 14);
    assert(blocks::light_emission(blocks::GLOWSTONE) == 15);
    assert(blocks::has_gravity(blocks::SAND) && !blocks::has_gravity(blocks::STONE));
    assert(!blocks::can_harvest(blocks::BEDROCK, blocks::ToolKind.Pickaxe, 4));
    assert(blocks::can_harvest(blocks::DIAMOND_ORE, blocks::ToolKind.Pickaxe, 3));
    assert(!blocks::can_harvest(blocks::DIAMOND_ORE, blocks::ToolKind.Pickaxe, 2));
    assert(blocks::break_ticks(blocks::BEDROCK, blocks::ToolKind.Pickaxe, 4, 8.0) == -1);
    assert(blocks::break_ticks(blocks::STONE, blocks::ToolKind.Pickaxe, 4, 8.0) > 0);

    let sw = item::props(item::ITEM_DIAMOND_SWORD);
    assert(sw.attack_damage == 7.0 && sw.max_stack == 1);
    let ch = item::props(item::ITEM_DIAMOND_CHESTPLATE);
    assert(ch.armor_points == 8.0 && ch.armor_toughness == 2.0);
}

fn test_combat_math() {
    // Critical hit 1.5x and water/status/ground/sprint guards
    assert(abs(combat::critical(7.0) - 10.5) < 0.0001);
    assert(combat::is_critical_hit(true, false, false, false));
    assert(!combat::is_critical_hit(false, false, false, false));
    assert(!combat::is_critical_hit(true, true, false, false));
    assert(!combat::is_critical_hit(true, false, true, false));
    assert(!combat::is_critical_hit(true, false, false, true));

    // Sweeping Edge damage curve (0 -> 1.0, lvl -> 1 + base * lvl/(lvl+1)) & sweep eligibility
    assert(abs(combat::vanilla_sweep_damage(7.0, 0) - 1.0) < 0.0001);
    assert(abs(combat::vanilla_sweep_damage(7.0, 1) - 4.5) < 0.0001);
    assert(abs(combat::vanilla_sweep_damage(6.0, 2) - 5.0) < 0.0001);
    assert(abs(combat::vanilla_sweep_damage(8.0, 3) - 7.0) < 0.0001);
    assert(combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 0.95, true, false, false));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 0.85, true, false, false));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 1.0, false, false, false));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 1.0, true, true, false));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 1.0, true, false, true));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_AXE, 1.0, true, false, false));

    // Crit-blocking status effects (Blindness, Slow Falling) & water/climbable checks
    var cw = world::World {};
    world::set_block(cw, 4, 64, 4, blocks::WATER);
    assert(player::is_player_in_water(cw, 4.5, 64.0, 4.5));
    assert(player::is_crit_blocking_block(blocks::WATER));
    var cp = player::Player {};
    assert(!player::has_effect(cp, player::EFFECT_BLINDNESS));
    assert(!player::has_effect(cp, player::EFFECT_SLOW_FALLING));
    let _ = player::apply_effect(cp, player::EFFECT_BLINDNESS, 0, 100);
    let _ = player::apply_effect(cp, player::EFFECT_SLOW_FALLING, 0, 100);
    assert(player::has_effect(cp, player::EFFECT_BLINDNESS));
    assert(player::has_effect(cp, player::EFFECT_SLOW_FALLING));

    // Full diamond armor (20 armor, 8 toughness) against 10 dmg:
    // b = 20 - 10/(2+2) = 17.5 -> 10 * (1 - 17.5/25) = 3.0
    let after_a = combat::after_armor(10.0, 20.0, 8.0);
    assert(abs(after_a - 3.0) < 0.0001);

    // Resistance level 2 -> 40% reduction
    assert(abs(combat::after_resistance(10.0, 2) - 6.0) < 0.0001);
    assert(combat::after_resistance(10.0, 5) == 0.0);

    // Fall damage (Go parity: fallSafeBlocks = 3.35):
    // walking off 3 blocks (3.0) or jumping off 2 blocks (3.2522) = 0; 4.0 = 1.0; 5.2 = 2.0
    assert(combat::fall_damage(3.0, 0) == 0.0);
    assert(combat::fall_damage(3.2522, 0) == 0.0);
    assert(abs(combat::fall_damage(4.0, 0) - 1.0) < 0.0001);
    assert(abs(combat::fall_damage(5.2, 0) - 2.0) < 0.0001);

    // Legacy yaw knockback vector
    let kb = combat::knockback_vector(0.0, true, 1);
    assert(kb.z > 1.0 && kb.y > 0.4);

    // Sword damage & sword detection (vanilla Java 1.9+ / 26.3 total attack damage)
    let copper_sword = item::id_by_name("minecraft:copper_sword");
    let golden_sword = item::id_by_name("minecraft:golden_sword");
    let netherite_sword = item::id_by_name("minecraft:netherite_sword");
    let trident_id = item::id_by_name("minecraft:trident");
    let mace_id = item::id_by_name("minecraft:mace");
    assert(combat::is_sword_item(item::ITEM_WOODEN_SWORD));
    assert(combat::is_sword_item(item::ITEM_STONE_SWORD));
    assert(combat::is_sword_item(copper_sword));
    assert(combat::is_sword_item(item::ITEM_IRON_SWORD));
    assert(combat::is_sword_item(golden_sword));
    assert(combat::is_sword_item(item::ITEM_DIAMOND_SWORD));
    assert(combat::is_sword_item(netherite_sword));
    assert(!combat::is_sword_item(item::ITEM_APPLE));
    assert(!combat::is_sword_item(item::ITEM_DIAMOND_AXE));
    assert(!combat::is_sword_item(trident_id));
    assert(!combat::is_sword_item(mace_id));
    assert(abs(combat::sword_damage(item::ITEM_WOODEN_SWORD) - 4.0) < 0.0001);
    assert(abs(combat::sword_damage(golden_sword) - 4.0) < 0.0001);
    assert(abs(combat::sword_damage(item::ITEM_STONE_SWORD) - 5.0) < 0.0001);
    assert(abs(combat::sword_damage(copper_sword) - 5.0) < 0.0001);
    assert(abs(combat::sword_damage(item::ITEM_IRON_SWORD) - 6.0) < 0.0001);
    assert(abs(combat::sword_damage(item::ITEM_DIAMOND_SWORD) - 7.0) < 0.0001);
    assert(abs(combat::sword_damage(netherite_sword) - 8.0) < 0.0001);
    assert(abs(combat::sword_damage(item::ITEM_AIR) - 1.0) < 0.0001);

    // Axes, pickaxes, shovels, hoes, spears, trident, mace damage & attack speed (vanilla Java 26.3)
    let copper_axe = item::id_by_name("minecraft:copper_axe");
    let golden_axe = item::id_by_name("minecraft:golden_axe");
    let netherite_axe = item::id_by_name("minecraft:netherite_axe");
    assert(abs(combat::weapon_damage(item::ITEM_WOODEN_AXE) - 7.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_STONE_AXE) - 9.0) < 0.0001);
    assert(abs(combat::weapon_damage(copper_axe) - 9.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_IRON_AXE) - 9.0) < 0.0001);
    assert(abs(combat::weapon_damage(golden_axe) - 7.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_DIAMOND_AXE) - 9.0) < 0.0001);
    assert(abs(combat::weapon_damage(netherite_axe) - 10.0) < 0.0001);
    assert(abs(combat::attack_speed(item::ITEM_WOODEN_AXE) - 0.8) < 0.0001);
    assert(abs(combat::attack_speed(item::ITEM_STONE_AXE) - 0.8) < 0.0001);
    assert(abs(combat::attack_speed(copper_axe) - 0.8) < 0.0001);
    assert(abs(combat::attack_speed(item::ITEM_IRON_AXE) - 0.9) < 0.0001);
    assert(abs(combat::attack_speed(golden_axe) - 1.0) < 0.0001);
    assert(abs(combat::attack_speed(item::ITEM_DIAMOND_AXE) - 1.0) < 0.0001);
    assert(abs(combat::attack_speed(netherite_axe) - 1.0) < 0.0001);
    assert(abs(combat::weapon_damage(trident_id) - 9.0) < 0.0001);
    assert(abs(combat::attack_speed(trident_id) - 1.1) < 0.0001);
    assert(abs(combat::weapon_damage(mace_id) - 6.0) < 0.0001);
    assert(abs(combat::attack_speed(mace_id) - 0.6) < 0.0001);
    assert(abs(combat::weapon_damage(item::id_by_name("minecraft:copper_spear")) - 2.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::id_by_name("minecraft:netherite_spear")) - 5.0) < 0.0001);
    assert(abs(combat::attack_speed(item::id_by_name("minecraft:copper_hoe")) - 2.0) < 0.0001);
    assert(abs(combat::attack_speed(item::id_by_name("minecraft:iron_hoe")) - 3.0) < 0.0001);

    // Shield blocking & axe disable check
    let blk_dmg, was_blocked = combat::apply_shield_block(8.0, true, true);
    assert(was_blocked && blk_dmg == 0.0);
    let unblk_dmg, was_blocked2 = combat::apply_shield_block(8.0, true, false);
    assert(!was_blocked2 && abs(unblk_dmg - 8.0) < 0.0001);
    assert(combat::disables_shield(item::ITEM_DIAMOND_AXE));
    assert(!combat::disables_shield(item::ITEM_DIAMOND_SWORD));

    // Sweep damage (50% base, and Sweeping Edge scaling)
    assert(abs(combat::sweep_damage(8.0) - 4.0) < 0.0001);
    assert(abs(combat::sweep_damage_enchanted(8.0, 0) - 4.0) < 0.0001);
    assert(abs(combat::sweep_damage_enchanted(8.0, 3) - 7.0) < 0.0001); // 1 + 8 * 3/4 = 7.0

    // AttackSwing pipeline (mob vs armored player)
    let swing = combat::build_swing(item::ITEM_DIAMOND_SWORD, true, false, false);
    assert(swing.is_sweep && abs(swing.base_damage - 7.0) < 0.0001);
    assert(abs(combat::swing_final_damage(swing, 20.0, 8.0, 0, false) - 7.0) < 0.0001);
    assert(combat::swing_final_damage(swing, 20.0, 8.0, 0, true) < 3.0);
    let axe_swing = combat::build_swing(item::ITEM_DIAMOND_AXE, true, false, false);
    assert(!axe_swing.is_sweep && abs(axe_swing.base_damage - 9.0) < 0.0001);

    // Velocity-preserving LivingEntity.knockback
    let v0 = combat::Vec3 { x: 0.2, y: 0.1, z: 0.0 };
    // Attacker at +X relative to victim => victim pushed toward -X
    let v1 = combat::knockback(v0, 0.4, 1.0, 0.0, 0.0, true);
    assert(abs(v1.x - (0.1 - 0.4)) < 0.0001);
    assert(abs(v1.y - 0.4) < 0.0001); // min(0.4, 0.05 + 0.4) = 0.4
    // In-air preserves vertical velocity
    let v_air = combat::knockback(combat::Vec3 { x: 0.0, y: -0.25, z: 0.0 }, 0.4, 0.0, 1.0, 0.0, false);
    assert(abs(v_air.y - (-0.25)) < 0.0001 && abs(v_air.z - (-0.4)) < 0.0001);
    // Knockback resistance = 1.0 negates knockback completely
    let v_res = combat::knockback(v0, 0.4, 1.0, 0.0, 1.0, true);
    assert(abs(v_res.x - v0.x) < 0.0001 && abs(v_res.y - v0.y) < 0.0001);

    // I-frames constants
    assert(combat::INVULN_TICKS == 10 && combat::IFRAMES_TICKS == 20);
    assert(combat::is_invulnerable(1) && !combat::is_invulnerable(0));

    // 1:1 Bedrock mechanics mode (no cooldown, no sweep, exact Bedrock weapon damages)
    assert(!combat::is_bedrock_mechanics());
    combat::set_bedrock_mechanics(true);
    assert(combat::is_bedrock_mechanics());

    // Zero attack cooldown & full damage on every swing
    assert(abs(combat::attack_cooldown_progress(0, "minecraft:diamond_sword") - 1.0) < 0.0001);
    assert(abs(combat::attack_cooldown_progress_item(0, item::ITEM_WOODEN_AXE) - 1.0) < 0.0001);
    assert(abs(combat::attack_cooldown_strength(0.0, 25.0) - 1.0) < 0.0001);
    assert(abs(combat::attack_cooldown_multiplier(0.0, 25.0) - 1.0) < 0.0001);
    assert(abs(combat::scale_attack_damage(8.0, 0.0, 12.5) - 8.0) < 0.0001);

    // No sweep attack in Bedrock mode
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 1.0, true, false, false));
    let br_swing = combat::build_swing(item::ITEM_DIAMOND_SWORD, true, false, false);
    assert(!br_swing.is_sweep && abs(br_swing.base_damage - 8.0) < 0.0001);

    // Exact Bedrock weapon damages (swords, axes, pickaxes, shovels, hoes, trident, mace, fist)
    assert(abs(combat::weapon_damage(item::ITEM_WOODEN_SWORD) - 5.0) < 0.0001);
    assert(abs(combat::weapon_damage(golden_sword) - 5.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_STONE_SWORD) - 6.0) < 0.0001);
    assert(abs(combat::weapon_damage(copper_sword) - 6.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_IRON_SWORD) - 7.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_DIAMOND_SWORD) - 8.0) < 0.0001);
    assert(abs(combat::weapon_damage(netherite_sword) - 9.0) < 0.0001);

    assert(abs(combat::weapon_damage(item::ITEM_WOODEN_AXE) - 4.0) < 0.0001);
    assert(abs(combat::weapon_damage(golden_axe) - 4.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_STONE_AXE) - 5.0) < 0.0001);
    assert(abs(combat::weapon_damage(copper_axe) - 5.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_IRON_AXE) - 6.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_DIAMOND_AXE) - 7.0) < 0.0001);
    assert(abs(combat::weapon_damage(netherite_axe) - 8.0) < 0.0001);

    assert(abs(combat::bedrock_weapon_damage("minecraft:wooden_pickaxe") - 3.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:golden_pickaxe") - 3.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:stone_pickaxe") - 4.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:copper_pickaxe") - 4.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:iron_pickaxe") - 5.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:diamond_pickaxe") - 6.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:netherite_pickaxe") - 7.0) < 0.0001);

    assert(abs(combat::bedrock_weapon_damage("minecraft:wooden_shovel") - 2.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:golden_shovel") - 2.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:stone_shovel") - 3.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:copper_shovel") - 3.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:iron_shovel") - 4.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:diamond_shovel") - 5.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:netherite_shovel") - 6.0) < 0.0001);

    assert(abs(combat::bedrock_weapon_damage("minecraft:wooden_hoe") - 2.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:golden_hoe") - 2.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:stone_hoe") - 3.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:copper_hoe") - 3.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:iron_hoe") - 4.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:diamond_hoe") - 5.0) < 0.0001);
    assert(abs(combat::bedrock_weapon_damage("minecraft:netherite_hoe") - 6.0) < 0.0001);

    assert(abs(combat::weapon_damage(trident_id) - 9.0) < 0.0001);
    assert(abs(combat::weapon_damage(mace_id) - 6.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_AIR) - 1.0) < 0.0001);

    // Restore default Java mechanics mode
    combat::set_bedrock_mechanics(false);
    assert(!combat::is_bedrock_mechanics());
    assert(abs(combat::weapon_damage(item::ITEM_DIAMOND_SWORD) - 7.0) < 0.0001);
    assert(abs(combat::weapon_damage(item::ITEM_DIAMOND_AXE) - 9.0) < 0.0001);
}

fn test_experience_curves() {
    assert(experience::xp_to_next_level(0) == 7);
    assert(experience::xp_to_next_level(15) == 37);
    assert(experience::xp_to_next_level(16) == 42);
    assert(experience::xp_to_next_level(30) == 112);
    assert(experience::xp_to_next_level(31) == 121);

    assert(experience::total_xp_for_level(0) == 0);
    assert(experience::total_xp_for_level(1) == 7);
    assert(experience::total_xp_for_level(16) == 352);
    assert(experience::total_xp_for_level(30) == 1395);

    let st = experience::state_from_total_xp(1395);
    assert(st.level == 30 && st.progress < 0.001);
    let st2 = experience::add_levels(st, 2);
    assert(st2.level == 32);

    let orbs = experience::split_into_orbs(100);
    var sum: i32 = 0;
    for o in orbs { sum += o; }
    assert(sum == 100 && orbs[0] == 73);
}

fn test_rbac_permissions() {
    var eng = permission::Engine {};
    permission::init_defaults(eng);

    // Default user & case-insensitive lookup
    assert(permission::has_permission(eng, "Steve", "livingworld.command.help"));
    assert(permission::has_permission(eng, "STEVE", "LivingWorld.Command.Help"));
    assert(!permission::has_permission(eng, "Steve", "livingworld.command.gamemode"));

    // Group inheritance: moderator -> vip -> default + prefix resolution
    permission::add_user_group(eng, "Alex", "MODERATOR");
    assert(permission::has_permission(eng, "alex", "livingworld.command.gamemode"));
    assert(permission::has_permission(eng, "alex", "livingworld.command.tp"));
    assert(permission::has_permission(eng, "alex", "livingworld.command.help"));
    var pref: u8[>..] = [];
    assert(permission::prefix(eng, "alex", pref) && pref == "[Mod] ");

    // Admin wildcard + direct user permission short-circuits group permissions
    permission::add_user_group(eng, "AdminUser", "admin");
    assert(permission::has_permission(eng, "AdminUser", "anything.at.all"));
    assert(permission::prefix(eng, "AdminUser", pref) && pref == "[Admin] ");
    permission::set_user_permission(eng, "AdminUser", "livingworld.command.*", false);
    assert(!permission::has_permission(eng, "AdminUser", "livingworld.command.ban"));
    // foo.* also matches exact "foo" and NOT "foobar"
    assert(!permission::has_permission(eng, "AdminUser", "livingworld.command"));
    assert(permission::has_permission(eng, "AdminUser", "livingworld.commander"));

    // Weight-first precedence across groups: higher weight beats higher specificity
    let _ = permission::ensure_group(eng, "low_exact", 10, "");
    permission::set_group_permission(eng, "low_exact", "custom.fly.speed", true);
    let _ = permission::ensure_group(eng, "high_wild", 80, "[High] ");
    permission::set_group_permission(eng, "high_wild", "custom.fly.*", false);
    permission::add_user_group(eng, "WeightUser", "low_exact");
    permission::add_user_group(eng, "WeightUser", "high_wild");
    assert(!permission::has_permission(eng, "WeightUser", "custom.fly.speed"));
    assert(permission::prefix_for(eng, "WeightUser") == "[High] ");

    // Cycle protection in group DAG
    let _ = permission::ensure_group(eng, "cyc_a", 20, "");
    let _ = permission::ensure_group(eng, "cyc_b", 25, "");
    permission::add_group_parent(eng, "cyc_a", "cyc_b");
    permission::add_group_parent(eng, "cyc_b", "cyc_a");
    permission::set_group_permission(eng, "cyc_b", "cycle.ok", true);
    permission::add_user_group(eng, "CycleUser", "cyc_a");
    assert(permission::has_permission(eng, "CycleUser", "cycle.ok"));

    // Equal-weight child group prefix must beat parent group prefix
    let _ = permission::ensure_group(eng, "eq_parent", 40, "[Parent] ");
    let _ = permission::ensure_group(eng, "eq_child", 40, "[Child] ");
    permission::add_group_parent(eng, "eq_child", "eq_parent");
    permission::add_user_group(eng, "EqPrefixUser", "eq_child");
    assert(permission::prefix_for(eng, "EqPrefixUser") == "[Child] ");

    // Operator bypass
    permission::set_op(eng, "Aofsnorth", true);
    assert(permission::has_permission(eng, "Aofsnorth", "livingworld.super.secret"));

    // JSON persistence round-trip (save_file + load_file + load_or_create_file)
    let tmp_path = "tmp_test_permissions_rbac.json";
    let _ = delete_file(tmp_path);
    assert(permission::save_file(eng, tmp_path));
    var reloaded = permission::Engine {};
    assert(permission::load_file(reloaded, tmp_path));
    assert(permission::has_permission(reloaded, "alex", "livingworld.command.gamemode"));
    assert(!permission::has_permission(reloaded, "WeightUser", "custom.fly.speed"));
    assert(permission::has_permission(reloaded, "Aofsnorth", "livingworld.super.secret"));
    assert(permission::prefix_for(reloaded, "AdminUser") == "[Admin] ");
    let _ = delete_file(tmp_path);

    var created = permission::Engine {};
    assert(permission::load_or_create_file(created, tmp_path));
    assert(file_exists(tmp_path));
    assert(permission::has_permission(created, "Nobody", "livingworld.command.help"));
    let _ = delete_file(tmp_path);
}

fn flat_floor_63(bx: i32, by: i32, bz: i32) -> bool {
    let _ = bx + bz;
    return by <= 63;
}

fn floor_and_wall_x11(bx: i32, by: i32, bz: i32) -> bool {
    let _ = bz;
    return by <= 63 || bx >= 11;
}

fn test_loot_and_drops() {
    var r = rng { 42 };
    let d_stone = loot::eval_block_loot(blocks::STONE, false, 0, r);
    assert(d_stone.stack.item_id == item::ITEM_COBBLESTONE && d_stone.stack.count == 1);
    let d_silk = loot::eval_block_loot(blocks::STONE, true, 0, r);
    assert(d_silk.stack.item_id == item::ITEM_STONE);
    let d_glass = loot::eval_block_loot(blocks::GLASS, false, 0, r);
    assert(item::is_empty(d_glass.stack));
    let d_dia = loot::eval_block_loot(blocks::DIAMOND_ORE, false, 3, r);
    assert(d_dia.stack.item_id == item::ITEM_DIAMOND && d_dia.xp >= 3);

    // Drop merge + solid-ground landing & settle + pickup
    var store = drops::Store {};
    let id1 = drops::spawn(store, 10.0, 64.5, 10.0, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4 });
    let id2 = drops::spawn(store, 10.2, 64.5, 10.1, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 6 });
    assert(id1 == id2 && drops::active_count(store) == 1);
    for _ in 40 { drops::tick_physics(store, flat_floor_63); }
    let idx1 = drops::find_drop(store, id1);
    assert(idx1 >= 0);
    // Settled on top of floor block y=63 -> resting at y=64.0 with zero velocity!
    assert(store.items[idx1].on_ground && abs(store.items[idx1].y - 64.0) < 0.001);
    assert(store.items[idx1].vx == 0.0 && store.items[idx1].vy == 0.0 && store.items[idx1].vz == 0.0);
    let picked, ok = drops::try_pickup(store, store.items[idx1].x, 64.0, store.items[idx1].z);
    assert(ok && picked.count == 10 && drops::active_count(store) == 0);

    // Wall collision blocks horizontal movement
    let wid = drops::spawn_with_vel(store, 10.5, 64.0, 10.5, 0.8, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_DIRT, count: 1 }, 0);
    drops::tick_physics(store, floor_and_wall_x11);
    let widx = drops::find_drop(store, wid);
    assert(widx >= 0 && store.items[widx].x < 11.0 && store.items[widx].vx == 0.0);

    // claim_drop vs remove_drop despawn_notified semantics
    assert(drops::remove_drop(store, wid));
    assert(!store.items[widx].alive && !store.items[widx].despawn_notified);
    let cid = drops::spawn_with_vel(store, 5.0, 64.0, 5.0, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 }, 0);
    let cidx = drops::find_drop(store, cid);
    assert(drops::claim_drop(store, cid));
    assert(!store.items[cidx].alive && store.items[cidx].despawn_notified);

    // spawn_from_player: forward throw arc + 40-tick pickup delay
    let tid = drops::spawn_from_player(store, 0.0, 65.5, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_APPLE, count: 2 });
    let tidx0 = drops::find_drop(store, tid);
    assert(tidx0 >= 0 && store.items[tidx0].vz > 0.25 && store.items[tidx0].vy > 0.05 && store.items[tidx0].pickup_delay == 40);
    for _ in 20 { drops::tick_physics(store, flat_floor_63); }
    let tidx1 = drops::find_drop(store, tid);
    assert(tidx1 >= 0);
    let _, early_ok = drops::try_pickup(store, store.items[tidx1].x, store.items[tidx1].y, store.items[tidx1].z);
    assert(!early_ok); // still in 40-tick delay
    for _ in 21 { drops::tick_physics(store, flat_floor_63); }
    let tidx2 = drops::find_drop(store, tid);
    assert(tidx2 >= 0);
    let t_pick, late_ok = drops::try_pickup(store, store.items[tidx2].x, store.items[tidx2].y, store.items[tidx2].z);
    assert(late_ok && t_pick.item_id == item::ITEM_APPLE && t_pick.count == 2);

    // Dead slot compaction & bounded array growth (and network despawn preservation)
    let net_id = drops::spawn_with_vel(store, 2.0, 64.0, 2.0, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_COAL, count: 1 }, 0);
    let nidx = drops::find_drop(store, net_id);
    assert(nidx >= 0);
    store.items[nidx].spawned_net = true;
    assert(drops::remove_drop(store, net_id));
    drops::tick_physics(store, flat_floor_63);
    // Must stay queued until bridge sets despawn_notified = true
    assert(store.items.len == 1 && !store.items[0].alive && !store.items[0].despawn_notified);
    store.items[0].despawn_notified = true;
    drops::tick_physics(store, flat_floor_63);
    assert(store.items.len == 0);
    for k in 50 {
        let did = drops::spawn_with_vel(store, k, 64.0, 0.0, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_STICK, count: 1 }, 0);
        assert(drops::claim_drop(store, did));
        let xid = drops::spawn_xp(store, 1, k, 64.0, 0.0);
        assert(drops::claim_orb(store, xid));
    }
    drops::tick_physics(store, flat_floor_63);
    assert(store.items.len == 0 && store.orbs.len == 0);

    // XPOrb: spawn + merge + physics settle + magnetic pull & pickup
    let oid1 = drops::spawn_xp(store, 5, 4.0, 65.0, 0.0);
    let oid2 = drops::spawn_xp(store, 7, 4.2, 65.0, 0.1);
    assert(oid1 == oid2 && drops::active_orb_count(store) == 1);
    for _ in 30 { drops::tick_physics(store, flat_floor_63); }
    let oidx = drops::find_orb(store, oid1);
    assert(oidx >= 0 && store.orbs[oidx].on_ground && abs(store.orbs[oidx].y - 64.0) < 0.001);
    // Player 4 blocks away pulls orb closer and eventually collects all 12 XP
    var got_xp: i32 = 0;
    for _ in 120 {
        got_xp += drops::tick_orbs_for_player(store, 0.0, 64.0, 0.0);
        drops::tick_physics(store, flat_floor_63);
        if got_xp > 0 { break; }
    }
    assert(got_xp == 12 && drops::active_orb_count(store) == 0);
}

fn test_anticheat() {
    // Legacy quick-check surface
    var prof = anticheat::Profile {};
    assert(anticheat::check_reach(0.0, 64.0, 0.0, 3.0, 64.0, 0.0, false, prof));
    assert(!anticheat::check_reach(0.0, 64.0, 0.0, 12.0, 64.0, 0.0, false, prof));
    assert(prof.violations == 1);
    assert(!anticheat::check_movement(2.5, 0.0, 0.0, true, false, prof));
    assert(prof.violations == 2);

    // Full Go-parity Engine
    var eng = anticheat::Engine {};
    anticheat::init_engine(eng, anticheat::default_config());

    var ctx = anticheat::PlayerCtx {
        key:        "player-uuid-1",
        name:       "Hacker",
        pos:        anticheat::Vec3 { x: 0.0, y: 64.0, z: 0.0 },
        eye_height: 1.62,
        yaw:        0.0,
        pitch:      0.0,
        sprinting:  false,
        on_ground:  true,
        latency_ms: 40,
        tps:        20.0,
        exempt:     false,
    };

    // Normal walking move produces zero outcomes
    var outs: anticheat::Outcome[>..] = [];
    var ok_move = anticheat::MoveEvent {
        from:    anticheat::Vec3 { x: 0.0, y: 64.0, z: 0.0 },
        to:      anticheat::Vec3 { x: 0.2, y: 64.0, z: 0.0 },
        dt:      0.05,
        real_dt: 0.05,
    };
    assert(anticheat::handle_move(eng, ctx, ok_move, outs) == 0 && !ok_move.cancelled);

    // Speed + Timer violation cancels movement and accumulates staged score
    var fast_move = anticheat::MoveEvent {
        from:    anticheat::Vec3 { x: 0.0, y: 64.0, z: 0.0 },
        to:      anticheat::Vec3 { x: 2.0, y: 64.0, z: 0.0 }, // 40 b/s
        dt:      0.05,
        real_dt: 0.02, // 2.5x timer speedup
    };
    let n_mv = anticheat::handle_move(eng, ctx, fast_move, outs);
    assert(n_mv == 2 && fast_move.cancelled);
    assert(anticheat::profile_score(eng, "player-uuid-1", anticheat::CHECK_SPEED) > 30.0);
    assert(anticheat::profile_score(eng, "player-uuid-1", anticheat::CHECK_TIMER) > 1.0);
    // Score > 30 crosses Ban threshold in default_config
    let speed_is_ban = match outs[0].action { Ban => true, _ => false };
    assert(speed_is_ban);

    // Combat checks: Reach + Autoclicker + KillAura (target directly behind player looking +Z)
    outs.clear();
    var bad_atk = anticheat::AttackEvent {
        target_pos: anticheat::Vec3 { x: 0.0, y: 65.62, z: -6.0 },
        interval:   0.02, // 50 CPS
    };
    let n_atk = anticheat::handle_attack(eng, ctx, bad_atk, outs);
    assert(n_atk == 3 && bad_atk.cancelled);

    // Lag & TPS compensation scales violation down and clamps at 0.25
    var lag_ctx = ctx;
    lag_ctx.latency_ms = 900;
    lag_ctx.tps = 10.0;
    assert(abs(anticheat::compensation(lag_ctx) - 0.25) < 0.0001);

    // Decay reduces accumulated scores
    let before_decay = anticheat::profile_score(eng, "player-uuid-1", anticheat::CHECK_REACH);
    anticheat::decay_all(eng);
    let after_decay = anticheat::profile_score(eng, "player-uuid-1", anticheat::CHECK_REACH);
    assert(after_decay < before_decay);

    // Exemption short-circuits all checks
    anticheat::set_exempt(eng, "player-uuid-1", true);
    outs.clear();
    var exempt_atk = anticheat::AttackEvent {
        target_pos: anticheat::Vec3 { x: 0.0, y: 65.62, z: -10.0 },
        interval:   0.01,
    };
    assert(anticheat::handle_attack(eng, ctx, exempt_atk, outs) == 0 && !exempt_atk.cancelled);

    // Sustained sprint-jumping over 120 ticks with periodic 2-tick UDP jitter must never setback
    anticheat::init_engine(anticheat::g_engine, anticheat::default_config());
    var sx: f64 = 0.0;
    for t in 120 {
        let jitter_2tick = (t % 17) == 0;
        let dt = if jitter_2tick { 0.10 } else { 0.05 };
        let phase = t % 10;
        let step = if jitter_2tick { 0.88 } else if phase == 0 { 0.48 } else { 0.36 };
        let dy = if phase == 0 { 0.42 } else { 0.0 };
        let on_g = phase == 9;
        let allowed = anticheat::check_player_move_dt(
            "SprintJumper", sx, 64.0, 0.0, sx + step, 64.0 + dy, 0.0, 0.0, 0.0, true, on_g, false, dt, 1.0,
        );
        assert(allowed);
        sx += step;
        anticheat::decay_all(anticheat::g_engine);
    }
    assert(anticheat::profile_score(anticheat::g_engine, "SprintJumper", anticheat::CHECK_SPEED) == 0.0);

    // Genuine speed/teleport hack triggers setback AND resets CHECK_SPEED score to prevent rollback spirals
    anticheat::forget(anticheat::g_engine, "SpeedHacker");
    let hack_ok = anticheat::check_player_move_dt(
        "SpeedHacker", 0.0, 64.0, 0.0, 3.0, 64.0, 0.0, 0.0, 0.0, true, false, false, 0.05, 1.0,
    );
    assert(!hack_ok);
    assert(anticheat::profile_score(anticheat::g_engine, "SpeedHacker", anticheat::CHECK_SPEED) == 0.0);
    anticheat::forget(anticheat::g_engine, "SprintJumper");
    anticheat::forget(anticheat::g_engine, "SpeedHacker");

    // Player movement anticheat multiplier accounts for Speed effect, ice, and knockback invulnerability
    var mw = world::World {};
    mw.is_superflat = true;
    world::set_block(mw, 0, 3, 0, blocks::GRASS_BLOCK);
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "Runner", version::Edition.Bedrock, 0.5, 4.0, 0.5, 0);
    assert(abs(player::movement_anticheat_mult(pmgr.players[pidx], mw) - 1.0) < 0.001);
    world::set_block(mw, 0, 3, 0, blocks::ICE);
    assert(player::movement_anticheat_mult(pmgr.players[pidx], mw) > 1.7);
    player::apply_effect(pmgr.players[pidx], player::EFFECT_SPEED, 1, 200);
    assert(player::movement_anticheat_mult(pmgr.players[pidx], mw) > 2.4);
    pmgr.players[pidx].invuln_ticks = 10;
    assert(player::movement_anticheat_mult(pmgr.players[pidx], mw) >= 3.9);
}

fn test_commands() {
    var w = world::World {};
    w.is_superflat = true;
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);

    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 10.0, 64.0, 20.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Bedrock, 30.0, 70.0, -5.0, 0);
    permission::set_op(perms, "Steve", true);

    // Quoted tokenizer
    let toks = command::tokenize_args("kick Alex \"griefing spawn area\"");
    assert(toks.tokens.len == 3 && toks.tokens[2] == "griefing spawn area");

    // /help (non-op vs op) & /ver alias & /list
    let h_alex = command::dispatch("Alex", false, "/help", w, pmgr, perms);
    assert(h_alex.ok && !contains_str(h_alex.output, "/stop"));
    let h_steve = command::dispatch("Steve", false, "/help", w, pmgr, perms);
    assert(h_steve.ok && contains_str(h_steve.output, "/stop"));
    let v_res = command::dispatch("Alex", false, "/ver", w, pmgr, perms);
    assert(v_res.ok && contains_str(v_res.output, "LivingWorld"));
    let l_res = command::dispatch("Alex", false, "/list", w, pmgr, perms);
    assert(l_res.ok && contains_str(l_res.output, "Steve") && contains_str(l_res.output, "Alex"));

    // /gm alias + shorthand modes + invalid mode rejection
    let gm1 = command::dispatch("Steve", false, "/gm c Alex", w, pmgr, perms);
    assert(gm1.ok && pmgr.players[a_idx].gamemode == 1);
    let gm2 = command::dispatch("Steve", false, "/gm sp", w, pmgr, perms);
    assert(gm2.ok && pmgr.players[s_idx].gamemode == 3);
    let gm_bad = command::dispatch("Steve", false, "/gm bogus", w, pmgr, perms);
    assert(!gm_bad.ok);

    // /tp & /teleport: relative ~ float coords and player-to-player
    let tp1 = command::dispatch("Steve", false, "/teleport ~2.5 ~-4 ~1.5", w, pmgr, perms);
    assert(tp1.ok && abs(pmgr.players[s_idx].x - 12.5) < 0.001 && abs(pmgr.players[s_idx].y - 60.0) < 0.001);
    let tp2 = command::dispatch("Steve", false, "/tp Alex", w, pmgr, perms);
    assert(tp2.ok && abs(pmgr.players[s_idx].x - 30.0) < 0.001 && abs(pmgr.players[s_idx].z - (-5.0)) < 0.001);

    // /time midnight shorthand + /time add + /weather aliases
    let t1 = command::dispatch("Steve", false, "/time midnight", w, pmgr, perms);
    assert(t1.ok && w.daytime == 18000);
    let t2 = command::dispatch("Steve", false, "/time add 7000", w, pmgr, perms);
    assert(t2.ok && w.daytime == 1000);
    let w1 = command::dispatch("Steve", false, "/weather storm", w, pmgr, perms);
    let is_thunder = match w.weather_state.phase { Thunder => true, _ => false };
    assert(w1.ok && is_thunder);
    let w2 = command::dispatch("Steve", false, "/weather sunny", w, pmgr, perms);
    let is_clear = match w.weather_state.phase { Clear => true, _ => false };
    assert(w2.ok && is_clear);

    // /setblock & /fill with relative ~ coords + volume limit guard
    let sb = command::dispatch("Steve", false, "/setblock ~1 ~0 ~0 obsidian", w, pmgr, perms);
    assert(sb.ok && world::get_block(w, 31, 70, -5) == blocks::OBSIDIAN);
    let fl = command::dispatch("Steve", false, "/fill 0 10 0 1 11 1 stone", w, pmgr, perms);
    assert(fl.ok && fl.arg_i32 == 8 && world::get_block(w, 1, 11, 1) == blocks::STONE);
    let fl_big = command::dispatch("Steve", false, "/fill 0 0 0 100 100 100 stone", w, pmgr, perms);
    assert(!fl_big.ok);

    // /summon with relative coords, full Go species list, + invalid mob rejected
    let sum_ok = command::dispatch("Steve", false, "/summon minecraft:zombie ~2 ~ ~-1", w, pmgr, perms);
    let is_summon = match sum_ok.action { SummonMob => true, _ => false };
    assert(sum_ok.ok && is_summon && sum_ok.extra_text == "minecraft:zombie" && abs(sum_ok.fx - 32.0) < 0.001);
    assert(command::dispatch("Steve", false, "/summon phantom", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/summon bogged", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/summon zombie_villager", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/summon cave_spider", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/summon magma_cube", w, pmgr, perms).ok);
    let sum_bad = command::dispatch("Steve", false, "/summon dragon_bogus", w, pmgr, perms);
    assert(!sum_bad.ok);

    // Overflow / out-of-bounds integer & coordinate guards + >32-char name normalization
    let _, ovf_ok = command::parse_strict_i64("9999999999999999999999");
    assert(!ovf_ok);
    assert(!command::dispatch("Steve", false, "/setblock 99999999999999999999 64 0 stone", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/setblock 40000000 64 0 stone", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/fill 2147483647 0 0 2147483647 0 0 stone", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/tp Steve 999999999 64 0", w, pmgr, perms).ok);
    assert(command::lower_copy96("MINECRAFT:WAXED_WEATHERED_CUT_COPPER_STAIRS") == "minecraft:waxed_weathered_cut_copper_stairs");

    // /give both self syntax and target syntax
    let g_self = command::dispatch("Steve", false, "/give diamond 3", w, pmgr, perms);
    assert(g_self.ok && pmgr.players[s_idx].inventory[0].item_id == item::ITEM_DIAMOND && pmgr.players[s_idx].inventory[0].count == 3);
    let g_other = command::dispatch("Steve", false, "/give Alex torch 8", w, pmgr, perms);
    assert(g_other.ok && pmgr.players[a_idx].inventory[0].item_id == item::ITEM_TORCH && pmgr.players[a_idx].inventory[0].count == 8);

    // /msg, /tell, /w, /me, /say, /kick
    let pm_res = command::dispatch("Alex", false, "/tell Steve \"hello there\"", w, pmgr, perms);
    let is_pm = match pm_res.action { PrivateMessage => true, _ => false };
    assert(pm_res.ok && is_pm && pm_res.target_name == "Steve" && contains_str(pm_res.extra_text, "hello there"));
    let me_res = command::dispatch("Alex", false, "/me waves hello", w, pmgr, perms);
    assert(me_res.ok && me_res.output == "* Alex waves hello");
    let kick_res = command::dispatch("Steve", false, "/kick Alex \"AFK timeout\"", w, pmgr, perms);
    let is_kick = match kick_res.action { KickPlayer => true, _ => false };
    assert(kick_res.ok && is_kick && kick_res.target_name == "Alex" && kick_res.extra_text == "AFK timeout");

    // /xp & /experience with L suffix, levels unit, and query
    let xp1 = command::dispatch("Steve", false, "/experience add Alex 5L", w, pmgr, perms);
    assert(xp1.ok && pmgr.players[a_idx].xp_state.level == 5);
    let xp2 = command::dispatch("Steve", false, "/xp add Alex 3 levels", w, pmgr, perms);
    assert(xp2.ok && pmgr.players[a_idx].xp_state.level == 8);
    let xp_q = command::dispatch("Steve", false, "/xp query Alex", w, pmgr, perms);
    assert(xp_q.ok && contains_str(xp_q.output, "Level 8") && contains_str(xp_q.output, "orbs"));

    // /perm aliases (group, check, set, grant, revoke) & /op, /ops, /deop
    let p_grp = command::dispatch("Steve", false, "/perms group Alex vip", w, pmgr, perms);
    assert(p_grp.ok && contains_str(p_grp.output, "[VIP] "));
    let p_chk = command::dispatch("Steve", false, "/perm check Alex livingworld.command.tp", w, pmgr, perms);
    assert(p_chk.ok && contains_str(p_chk.output, "allowed=true"));
    let p_set = command::dispatch("Steve", false, "/permission set Alex livingworld.command.tp false", w, pmgr, perms);
    assert(p_set.ok && !permission::has_permission(perms, "Alex", "livingworld.command.tp"));
    let ops_res = command::dispatch("Steve", false, "/ops", w, pmgr, perms);
    assert(ops_res.ok && contains_str(ops_res.output, "steve"));

    // /stop permission gate
    let stop_deny = command::dispatch("Alex", false, "/stop", w, pmgr, perms);
    assert(!stop_deny.ok && !stop_deny.request_stop);
    let stop_ok = command::dispatch("Console", true, "/stop", w, pmgr, perms);
    assert(stop_ok.ok && stop_ok.request_stop);

    // Registry single-source-of-truth /help & /help <cmd> + @s/@p target selectors
    assert(command::spec_count() == 23);
    let tp_sp, tp_ok = command::find_spec("teleport");
    assert(tp_ok && tp_sp.name == "tp");
    let help_all = command::dispatch("Console", true, "/help", w, pmgr, perms);
    assert(help_all.ok && contains_str(help_all.output, "/gamemode") && contains_str(help_all.output, "/whitelist"));
    let help_player = command::dispatch("Alex", false, "/help", w, pmgr, perms);
    assert(help_player.ok && contains_str(help_player.output, "/list") && !contains_str(help_player.output, "/stop"));
    let help_tp = command::dispatch("Alex", false, "/help teleport", w, pmgr, perms);
    assert(help_tp.ok && contains_str(help_tp.output, "/tp"));
    let gm_self = command::dispatch("Steve", false, "/gm 1 @s", w, pmgr, perms);
    assert(gm_self.ok && gm_self.target_name == "Steve");
    let xp_near = command::dispatch("Steve", false, "/xp query @p", w, pmgr, perms);
    assert(xp_near.ok && contains_str(xp_near.output, "Level"));
}

fn test_crafting() {
    // 2x2: Oak Log -> 4 Oak Planks (matches anywhere in grid)
    let log_grid: u16[4] = [0, 0, 0, item::ITEM_OAK_LOG];
    let planks = crafting::match_grid(log_grid, 2, 2);
    assert(planks.item_id == item::ITEM_OAK_PLANKS && planks.count == 4);

    // 2x2: 2 Planks -> 4 Sticks, Coal + Stick -> 4 Torches, Redstone + Stick -> Redstone Torch, 4 Planks -> Crafting Table
    let stick_grid: u16[4] = [0, item::ITEM_OAK_PLANKS, 0, item::ITEM_OAK_PLANKS];
    let sticks = crafting::match_grid(stick_grid, 2, 2);
    assert(sticks.item_id == item::ITEM_STICK && sticks.count == 4);

    let torch_grid: u16[4] = [item::ITEM_COAL, 0, item::ITEM_STICK, 0];
    let torches = crafting::match_grid(torch_grid, 2, 2);
    assert(torches.item_id == item::ITEM_TORCH && torches.count == 4);

    let rt_grid: u16[4] = [item::ITEM_REDSTONE, 0, item::ITEM_STICK, 0];
    let rtorches = crafting::match_grid(rt_grid, 2, 2);
    assert(rtorches.item_id == item::ITEM_REDSTONE_TORCH && rtorches.count == 1);

    let table_grid: u16[4] = [item::ITEM_OAK_PLANKS, item::ITEM_OAK_PLANKS, item::ITEM_OAK_PLANKS, item::ITEM_OAK_PLANKS];
    let table = crafting::match_grid(table_grid, 2, 2);
    assert(table.item_id == item::ITEM_CRAFTING_TABLE && table.count == 1);

    // 3x3: Diamond Pickaxe, Mirrored Iron Axe, Chest, Furnace, Diamond Chestplate, Bread
    let d = item::ITEM_DIAMOND;
    let s = item::ITEM_STICK;
    let pick_grid: u16[9] = [d, d, d, 0, s, 0, 0, s, 0];
    let pick = crafting::match_grid(pick_grid, 3, 3);
    assert(pick.item_id == item::ITEM_DIAMOND_PICKAXE && pick.count == 1);

    let fe = item::ITEM_IRON_INGOT;
    let axe_right: u16[9] = [0, fe, fe, 0, s, fe, 0, s, 0];
    let axe = crafting::match_grid(axe_right, 3, 3);
    assert(axe.item_id == item::ITEM_IRON_AXE && axe.count == 1);

    let p = item::ITEM_OAK_PLANKS;
    let chest_grid: u16[9] = [p, p, p, p, 0, p, p, p, p];
    let chest = crafting::match_grid(chest_grid, 3, 3);
    assert(chest.item_id == item::ITEM_CHEST && chest.count == 1);

    let cp_grid: u16[9] = [d, 0, d, d, d, d, d, d, d];
    let cp = crafting::match_grid(cp_grid, 3, 3);
    assert(cp.item_id == item::ITEM_DIAMOND_CHESTPLATE && cp.count == 1);

    let w = item::ITEM_WHEAT;
    let bread_grid: u16[9] = [0, 0, 0, w, w, w, 0, 0, 0];
    let bread = crafting::match_grid(bread_grid, 3, 3);
    assert(bread.item_id == item::ITEM_BREAD && bread.count == 1);

    // Live ingredient consumption via craft_once
    var stacks: item::ItemStack[4] = [
        item::ItemStack { item_id: item::ITEM_COAL, count: 2 },
        item::empty_stack(),
        item::ItemStack { item_id: item::ITEM_STICK, count: 1 },
        item::empty_stack(),
    ];
    let out1, ok1 = crafting::craft_once(stacks, 2, 2);
    assert(ok1 && out1.item_id == item::ITEM_TORCH && out1.count == 4);
    assert(stacks[0].count == 1 && item::is_empty(stacks[2]));
    let _, ok2 = crafting::craft_once(stacks, 2, 2);
    assert(!ok2);

    // 3x3 Furnace recipe (cobblestone ring)
    let cb = item::ITEM_COBBLESTONE;
    let furn_grid: u16[9] = [cb, cb, cb, cb, 0, cb, cb, cb, cb];
    let furn = crafting::match_grid(furn_grid, 3, 3);
    assert(furn.item_id == item::ITEM_FURNACE && furn.count == 1);

    // Shapeless fallback reachable across 2x1, 1x2, and 3x1 normalized shapes
    let rep_2x1: u16[4] = [item::ITEM_IRON_PICKAXE, item::ITEM_IRON_PICKAXE, 0, 0];
    let out_2x1 = crafting::match_grid(rep_2x1, 2, 2);
    assert(out_2x1.item_id == item::ITEM_IRON_PICKAXE && out_2x1.count == 1);
    let rep_1x2: u16[4] = [item::ITEM_DIAMOND_SWORD, 0, item::ITEM_DIAMOND_SWORD, 0];
    let out_1x2 = crafting::match_grid(rep_1x2, 2, 2);
    assert(out_1x2.item_id == item::ITEM_DIAMOND_SWORD && out_1x2.count == 1);
    let rep_3x1: u16[9] = [item::ITEM_DIAMOND_HELMET, 0, item::ITEM_DIAMOND_HELMET, 0, 0, 0, 0, 0, 0];
    let out_3x1 = crafting::match_grid(rep_3x1, 3, 3);
    assert(out_3x1.item_id == item::ITEM_DIAMOND_HELMET && out_3x1.count == 1);
}

fn test_containers_and_furnace() {
    var store = container::Store {};
    let cidx = container::ensure_chest(store, 10, 64, -5);
    store.chests[cidx].slots[0] = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 12 };
    store.chests[cidx].slots[26] = item::ItemStack { item_id: item::ITEM_TORCH, count: 32 };

    // Double chest pairing & slot 0..53 access + stack insert
    assert(!container::is_double_chest(store, 10, 64, -5));
    let cidx2 = container::ensure_chest(store, 11, 64, -5);
    assert(container::is_double_chest(store, 10, 64, -5));
    assert(container::find_adjacent_chest(store, 10, 64, -5) == cidx2);
    assert(container::double_chest_set_slot(store, cidx, cidx2, 53, item::ItemStack { item_id: item::ITEM_APPLE, count: 5 }));
    let got53 = container::double_chest_get_slot(store, cidx, cidx2, 53);
    assert(got53.item_id == item::ITEM_APPLE && got53.count == 5);
    assert(container::chest_insert_stack(store, cidx, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 4 }) == 0);
    assert(store.chests[cidx].slots[0].count == 16 && container::chest_occupied_slots(store, cidx) == 2);

    // Regular furnace (200 ticks per item)
    let fidx = container::ensure_furnace(store, 12, 64, -5);
    store.furnaces[fidx].input = item::ItemStack { item_id: item::ITEM_RAW_IRON, count: 2 };
    store.furnaces[fidx].fuel = item::ItemStack { item_id: item::ITEM_COAL, count: 1 };

    // Blast furnace (100 ticks = 2x speed for ores, rejects sand)
    let bidx = container::ensure_furnace_kind(store, 14, 64, -5, container::FurnaceKind.BlastFurnace);
    store.furnaces[bidx].input = item::ItemStack { item_id: item::ITEM_RAW_GOLD, count: 1 };
    store.furnaces[bidx].fuel = item::ItemStack { item_id: item::ITEM_WOODEN_SWORD, count: 1 }; // 200 ticks fuel
    assert(container::smelt_result_for_kind(item::ITEM_SAND, container::FurnaceKind.BlastFurnace) == item::ITEM_AIR);
    assert(container::smelt_result_for_kind(item::ITEM_RAW_IRON, container::FurnaceKind.Smoker) == item::ITEM_AIR);

    var smelted: i32 = 0;
    for _ in 100 {
        smelted += container::tick_furnaces(store);
    }
    // Blast furnace finished raw_gold in 100 ticks; regular furnace is halfway
    assert(store.furnaces[bidx].output.item_id == item::ITEM_GOLD_INGOT && store.furnaces[bidx].output.count == 1);
    assert(item::is_empty(store.furnaces[fidx].output));

    for _ in 300 {
        smelted += container::tick_furnaces(store);
    }
    assert(smelted == 3);
    assert(item::is_empty(store.furnaces[fidx].input));
    assert(store.furnaces[fidx].output.item_id == item::ITEM_IRON_INGOT && store.furnaces[fidx].output.count == 2);

    // LWC1 binary persistence round-trip with CRC-32 verification
    var encoded: u8[>..] = [];
    container::encode_lwc1(store, encoded);
    assert(encoded.len > 16 && encoded[0..4] == "LWC1");

    var store2 = container::Store {};
    assert(container::decode_lwc1(encoded, store2));
    let c2 = container::find_chest(store2, 10, 64, -5);
    assert(c2 >= 0 && store2.chests[c2].slots[0].item_id == item::ITEM_DIAMOND && store2.chests[c2].slots[0].count == 16);
    let f2 = container::find_furnace(store2, 12, 64, -5);
    assert(f2 >= 0 && store2.furnaces[f2].output.item_id == item::ITEM_IRON_INGOT && store2.furnaces[f2].output.count == 2);

    // LWC2 round-trip preserves FurnaceKind.BlastFurnace
    var encoded2: u8[>..] = [];
    container::encode_lwc2(store, encoded2);
    assert(encoded2.len > 16 && encoded2[0..4] == "LWC2");
    var store3 = container::Store {};
    assert(container::decode_lwc(encoded2, store3));
    let b3 = container::find_furnace(store3, 14, 64, -5);
    assert(b3 >= 0);
    let is_blast = match store3.furnaces[b3].kind { BlastFurnace => true, _ => false };
    assert(is_blast);

    // Inactive slot reuse for chests & furnaces (no unbounded array growth)
    let chest_len_before = store.chests.len;
    assert(container::remove_chest(store, 11, 64, -5));
    let reused_c = container::ensure_chest(store, 25, 64, -5);
    assert(reused_c >= 0 && store.chests.len == chest_len_before);
    let furn_len_before = store.furnaces.len;
    assert(container::remove_furnace(store, 14, 64, -5));
    let reused_f = container::ensure_furnace_kind(store, 26, 64, -5, container::FurnaceKind.Smoker);
    assert(reused_f >= 0 && store.furnaces.len == furn_len_before);

    // Persistent HopperData & DispenserData CRUD, slot/stack helpers, hopper<->dispenser I/O & LWC3 (ICR-BP11-04)
    let hidx = container::ensure_hopper(store, 30, 64, -5);
    let didx = container::ensure_dispenser(store, 31, 64, -5, false);
    let drop_idx = container::ensure_dispenser(store, 32, 64, -5, true);
    assert(container::find_hopper(store, 30, 64, -5) == hidx);
    assert(container::find_dispenser(store, 31, 64, -5) == didx);
    assert(container::find_dispenser(store, 32, 64, -5) == drop_idx);
    assert(!store.dispensers[didx].is_dropper && store.dispensers[drop_idx].is_dropper);

    assert(container::hopper_set_slot(store, hidx, 0, item::ItemStack { item_id: item::ITEM_IRON_INGOT, count: 60, durability: 0 }));
    assert(container::hopper_insert_stack(store, hidx, item::ItemStack { item_id: item::ITEM_IRON_INGOT, count: 10, durability: 0 }) == 0);
    assert(container::hopper_get_slot(store, hidx, 0).count == 64);
    assert(container::hopper_get_slot(store, hidx, 1).count == 6);
    assert(container::hopper_occupied_slots(store, hidx) == 2);
    assert(item::is_empty(container::hopper_get_slot(store, hidx, 99)));

    assert(container::dispenser_set_slot(store, didx, 0, item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 37 }));
    assert(container::dispenser_insert_stack(store, didx, item::ItemStack { item_id: item::ITEM_TORCH, count: 12, durability: 0 }) == 0);
    assert(container::dispenser_occupied_slots(store, didx) == 2);
    assert(container::dispenser_get_slot(store, didx, 0).durability == 37);
    assert(container::dispenser_get_slot(store, didx, 1).count == 12);

    // Hopper <-> Dispenser transfer via persistent Store
    var hcopy = store.hoppers[hidx];
    assert(container::hopper_push_to_dispenser(store, hcopy, drop_idx));
    assert(container::dispenser_get_slot(store, drop_idx, 0).item_id == item::ITEM_IRON_INGOT);
    assert(container::dispenser_get_slot(store, drop_idx, 0).count == 1);
    assert(container::hopper_pull_from_dispenser(store, hcopy, didx));
    store.hoppers[hidx] = hcopy;

    // LWC3 round-trip preserves hopper locked/cooldown/slots & dispenser is_dropper/durability
    store.hoppers[hidx].locked = true;
    store.hoppers[hidx].cooldown_ticks = 7;
    var encoded3: u8[>..] = [];
    container::encode_lwc3(store, encoded3);
    assert(encoded3.len >= 48 && encoded3[0..4] == "LWC3");
    var store_v3 = container::Store {};
    assert(container::decode_lwc(encoded3, store_v3));
    let h3 = container::find_hopper(store_v3, 30, 64, -5);
    assert(h3 >= 0 && store_v3.hoppers[h3].locked && store_v3.hoppers[h3].cooldown_ticks == 7);
    assert(container::hopper_get_slot(store_v3, h3, 2).item_id == item::ITEM_DIAMOND_PICKAXE);
    assert(container::hopper_get_slot(store_v3, h3, 2).durability == 37);
    let d3 = container::find_dispenser(store_v3, 32, 64, -5);
    assert(d3 >= 0 && store_v3.dispensers[d3].is_dropper);
    assert(container::dispenser_get_slot(store_v3, d3, 0).item_id == item::ITEM_IRON_INGOT);

    // Inactive hopper/dispenser slot reuse & inactive transfer rejection
    let hop_len_before = store.hoppers.len;
    assert(container::remove_hopper(store, 30, 64, -5));
    assert(container::find_hopper(store, 30, 64, -5) < 0);
    assert(container::ensure_hopper(store, 35, 64, -5) == hidx && store.hoppers.len == hop_len_before);
    let disp_len_before = store.dispensers.len;
    assert(container::remove_dispenser(store, 31, 64, -5));
    assert(!container::hopper_push_to_dispenser(store, hcopy, didx));
    assert(!container::hopper_pull_from_dispenser(store, hcopy, didx));
    assert(container::ensure_dispenser(store, 36, 64, -5, true) == didx && store.dispensers.len == disp_len_before);

    // Atomic decode_lwc: corrupt/truncated buffer leaves target Store untouched
    var truncated: u8[>..] = [];
    for i in (encoded2.len - 5) { truncated.push(encoded2[i]); }
    assert(!container::decode_lwc(truncated, store3));
    assert(container::find_chest(store3, 10, 64, -5) >= 0 && container::find_furnace(store3, 14, 64, -5) >= 0);
}

fn test_enchanting() {
    assert(enchant::id_by_name("sharpness") == enchant::ENCH_SHARPNESS);
    assert(enchant::id_by_name("minecraft:silk_touch") == enchant::ENCH_SILK_TOUCH);
    assert(enchant::id_by_name("sweeping_edge") == enchant::ENCH_SWEEPING_EDGE);
    assert(enchant::name_by_id(enchant::ENCH_MENDING) == "minecraft:mending");
    assert(enchant::max_level(enchant::ENCH_SHARPNESS) == 5);
    assert(enchant::max_level(enchant::ENCH_SILK_TOUCH) == 1);

    // Vanilla formulas: Sharpness V = +3.0, Efficiency V = +26.0, Protection IV = 4 EPF, Feather Falling IV = 12 EPF
    assert(abs(enchant::sharpness_bonus(5) - 3.0) < 0.0001);
    assert(abs(enchant::sharpness_bonus(1) - 1.0) < 0.0001);
    assert(enchant::sharpness_bonus(0) == 0.0);
    assert(abs(enchant::smite_bonus(4) - 10.0) < 0.0001);
    assert(abs(enchant::efficiency_bonus(5) - 26.0) < 0.0001);
    assert(enchant::protection_epf(4) == 4 && enchant::protection_epf(6) == 4);
    assert(enchant::feather_falling_epf(4) == 12);

    // EnchantSet attachment, mutual exclusions, and anvil combining
    var sword_ench = enchant::EnchantSet {};
    assert(enchant::set_enchant(sword_ench, enchant::ENCH_SHARPNESS, 3));
    assert(enchant::set_enchant(sword_ench, enchant::ENCH_UNBREAKING, 2));
    assert(!enchant::set_enchant(sword_ench, enchant::ENCH_SMITE, 5)); // conflicts with Sharpness
    assert(enchant::get_level(sword_ench, enchant::ENCH_SHARPNESS) == 3);
    assert(enchant::has_enchant(sword_ench, enchant::ENCH_UNBREAKING));

    var book_ench = enchant::EnchantSet {};
    assert(enchant::set_enchant(book_ench, enchant::ENCH_SHARPNESS, 3));
    assert(enchant::set_enchant(book_ench, enchant::ENCH_LOOTING, 2));
    assert(enchant::set_enchant(book_ench, enchant::ENCH_SMITE, 4) == false); // conflicts in same book
    let combined, anvil_cost = enchant::anvil_combine(sword_ench, book_ench);
    var comb_mut = combined;
    assert(enchant::get_level(comb_mut, enchant::ENCH_SHARPNESS) == 4); // 3 + 3 -> 4
    assert(enchant::get_level(comb_mut, enchant::ENCH_LOOTING) == 2);
    assert(anvil_cost == 6); // 4 + 2

    assert(!enchant::are_compatible(enchant::ENCH_SILK_TOUCH, enchant::ENCH_FORTUNE));
    assert(!enchant::are_compatible(enchant::ENCH_INFINITY, enchant::ENCH_MENDING));
    assert(enchant::is_applicable_to_item(enchant::ENCH_SHARPNESS, item::ITEM_DIAMOND_SWORD));
    assert(!enchant::is_applicable_to_item(enchant::ENCH_FORTUNE, item::ITEM_DIAMOND_SWORD));
    assert(enchant::is_applicable_to_item(enchant::ENCH_FORTUNE, item::ITEM_DIAMOND_PICKAXE));

    // Armor EPF aggregation & 20-EPF cap
    var boots = enchant::EnchantSet {};
    let _ = enchant::set_enchant(boots, enchant::ENCH_PROTECTION, 4);
    let _ = enchant::set_enchant(boots, enchant::ENCH_FEATHER_FALLING, 4);
    var chest = enchant::EnchantSet {};
    let _ = enchant::set_enchant(chest, enchant::ENCH_PROTECTION, 4);
    let armor: enchant::EnchantSet[2] = [boots, chest];
    let fall_epf = enchant::total_protection_epf(armor, true, false, false, false);
    assert(fall_epf == 20); // 4 + 12 + 4 = 20
    assert(abs(enchant::apply_epf_reduction(10.0, fall_epf) - 2.0) < 0.0001);

    var r = rng { 1337 };
    let costs = enchant::enchant_table_costs(15, r);
    assert(costs[0] >= 1 && costs[1] >= costs[0] && costs[2] >= 30);

    let se, sl = enchant::roll_enchant(item::ITEM_DIAMOND_SWORD, 2, r);
    assert((se == enchant::ENCH_SHARPNESS || se == enchant::ENCH_KNOCKBACK || se == enchant::ENCH_UNBREAKING) && sl >= 1);
    let pe, pl = enchant::roll_enchant(item::ITEM_DIAMOND_PICKAXE, 2, r);
    assert(pe != enchant::ENCH_NONE && pl >= 1);
    let ae, al = enchant::roll_enchant(item::ITEM_DIAMOND_BOOTS, 2, r);
    assert(ae != enchant::ENCH_NONE && al >= 1);
    let ne, nl = enchant::roll_enchant(item::ITEM_APPLE, 2, r);
    assert(ne == enchant::ENCH_NONE && nl == 0);
}
