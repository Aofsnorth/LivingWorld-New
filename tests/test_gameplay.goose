// Gameplay tests: blocks, items, combat math, XP curves, RBAC permissions, loot, drops, anticheat.
namespace test_gameplay;

import std;
import math;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.crafting;
import lw.gameplay.container;
import lw.gameplay.enchant;
import lw.gameplay.combat;
import lw.gameplay.experience;
import lw.gameplay.permission;
import lw.gameplay.loot;
import lw.gameplay.drops;
import lw.gameplay.anticheat;

fn run_all() {
    test_blocks_and_items();
    test_combat_math();
    test_experience_curves();
    test_rbac_permissions();
    test_loot_and_drops();
    test_anticheat();
    test_crafting();
    test_containers_and_furnace();
    test_enchanting();
    print("[PASS] test_gameplay");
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
    // Critical hit 1.5x
    assert(abs(combat::critical(7.0) - 10.5) < 0.0001);
    assert(combat::is_critical_hit(true, false, false, false));
    assert(!combat::is_critical_hit(true, true, false, false));
    assert(!combat::is_critical_hit(true, false, true, false));

    // Full diamond armor (20 armor, 8 toughness) against 10 dmg:
    // b = 20 - 10/(2+2) = 17.5 -> 10 * (1 - 17.5/25) = 3.0
    let after_a = combat::after_armor(10.0, 20.0, 8.0);
    assert(abs(after_a - 3.0) < 0.0001);

    // Resistance level 2 -> 40% reduction
    assert(abs(combat::after_resistance(10.0, 2) - 6.0) < 0.0001);
    assert(combat::after_resistance(10.0, 5) == 0.0);

    // Fall damage: 3 blocks = 0, 5.2 blocks = 3.0
    assert(combat::fall_damage(3.0, 0) == 0.0);
    assert(abs(combat::fall_damage(5.2, 0) - 3.0) < 0.0001);

    // Knockback
    let kb = combat::knockback_vector(0.0, true, 1);
    assert(kb.z > 1.0 && kb.y > 0.4);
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
    // Default user
    assert(permission::has_permission(eng, "Steve", "livingworld.command.help"));
    assert(!permission::has_permission(eng, "Steve", "livingworld.command.gamemode"));

    // Group inheritance: moderator -> vip -> default
    permission::add_user_group(eng, "Alex", "moderator");
    assert(permission::has_permission(eng, "Alex", "livingworld.command.gamemode"));
    assert(permission::has_permission(eng, "Alex", "livingworld.command.tp"));
    assert(permission::has_permission(eng, "Alex", "livingworld.command.help"));

    // Admin wildcard + explicit user negation overrides wildcard
    permission::add_user_group(eng, "AdminUser", "admin");
    assert(permission::has_permission(eng, "AdminUser", "anything.at.all"));
    permission::set_user_permission(eng, "AdminUser", "livingworld.command.ban", false);
    assert(!permission::has_permission(eng, "AdminUser", "livingworld.command.ban"));

    // Operator bypass
    permission::set_op(eng, "Aofsnorth", true);
    assert(permission::has_permission(eng, "Aofsnorth", "livingworld.super.secret"));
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

    var store = drops::Store {};
    let id1 = drops::spawn(store, 10.0, 64.0, 10.0, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4 });
    let id2 = drops::spawn(store, 10.2, 64.0, 10.1, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 6 });
    // Should merge into single drop
    assert(id1 == id2 && drops::active_count(store) == 1);
    for _ in 11 { drops::tick(store); }
    let picked, ok = drops::try_pickup(store, 10.0, 62.0, 10.0);
    assert(ok && picked.count == 10 && drops::active_count(store) == 0);
}

fn test_anticheat() {
    var prof = anticheat::Profile {};
    assert(anticheat::check_reach(0.0, 64.0, 0.0, 3.0, 64.0, 0.0, false, prof));
    assert(!anticheat::check_reach(0.0, 64.0, 0.0, 12.0, 64.0, 0.0, false, prof));
    assert(prof.violations == 1);
    assert(!anticheat::check_movement(2.5, 0.0, 0.0, true, false, prof));
    assert(prof.violations == 2);
}

fn test_crafting() {
    // 2x2: Oak Log -> 4 Oak Planks (matches anywhere in grid)
    let log_grid: u16[4] = [0, 0, 0, item::ITEM_OAK_LOG];
    let planks = crafting::match_grid(log_grid, 2, 2);
    assert(planks.item_id == item::ITEM_OAK_PLANKS && planks.count == 4);

    // 2x2: 2 Planks -> 4 Sticks, Coal + Stick -> 4 Torches, 4 Planks -> Crafting Table
    let stick_grid: u16[4] = [0, item::ITEM_OAK_PLANKS, 0, item::ITEM_OAK_PLANKS];
    let sticks = crafting::match_grid(stick_grid, 2, 2);
    assert(sticks.item_id == item::ITEM_STICK && sticks.count == 4);

    let torch_grid: u16[4] = [item::ITEM_COAL, 0, item::ITEM_STICK, 0];
    let torches = crafting::match_grid(torch_grid, 2, 2);
    assert(torches.item_id == item::ITEM_TORCH && torches.count == 4);

    let table_grid: u16[4] = [item::ITEM_OAK_PLANKS, item::ITEM_OAK_PLANKS, item::ITEM_OAK_PLANKS, item::ITEM_OAK_PLANKS];
    let table = crafting::match_grid(table_grid, 2, 2);
    assert(table.item_id == item::ITEM_CRAFTING_TABLE && table.count == 1);

    // 3x3: Diamond Pickaxe, Iron Sword, Chest, Diamond Chestplate, Bread
    let d = item::ITEM_DIAMOND;
    let s = item::ITEM_STICK;
    let pick_grid: u16[9] = [d, d, d, 0, s, 0, 0, s, 0];
    let pick = crafting::match_grid(pick_grid, 3, 3);
    assert(pick.item_id == item::ITEM_DIAMOND_PICKAXE && pick.count == 1);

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
}

fn test_containers_and_furnace() {
    var store = container::Store {};
    let cidx = container::ensure_chest(store, 10, 64, -5);
    store.chests[cidx].slots[0] = item::ItemStack { item_id: item::ITEM_DIAMOND, count: 12 };
    store.chests[cidx].slots[26] = item::ItemStack { item_id: item::ITEM_TORCH, count: 32 };

    let fidx = container::ensure_furnace(store, 12, 64, -5);
    store.furnaces[fidx].input = item::ItemStack { item_id: item::ITEM_RAW_IRON, count: 2 };
    store.furnaces[fidx].fuel = item::ItemStack { item_id: item::ITEM_COAL, count: 1 };

    var smelted: i32 = 0;
    for _ in 400 {
        smelted += container::tick_furnaces(store);
    }
    assert(smelted == 2);
    assert(item::is_empty(store.furnaces[fidx].input));
    assert(store.furnaces[fidx].output.item_id == item::ITEM_IRON_INGOT && store.furnaces[fidx].output.count == 2);

    // LWC1 binary persistence round-trip with CRC-32 verification
    var encoded: u8[>..] = [];
    container::encode_lwc1(store, encoded);
    assert(encoded.len > 16 && encoded[0..4] == "LWC1");

    var store2 = container::Store {};
    assert(container::decode_lwc1(encoded, store2));
    let c2 = container::find_chest(store2, 10, 64, -5);
    assert(c2 >= 0 && store2.chests[c2].slots[0].item_id == item::ITEM_DIAMOND && store2.chests[c2].slots[0].count == 12);
    let f2 = container::find_furnace(store2, 12, 64, -5);
    assert(f2 >= 0 && store2.furnaces[f2].output.item_id == item::ITEM_IRON_INGOT && store2.furnaces[f2].output.count == 2);
}

fn test_enchanting() {
    assert(enchant::id_by_name("sharpness") == enchant::ENCH_SHARPNESS);
    assert(enchant::id_by_name("minecraft:silk_touch") == enchant::ENCH_SILK_TOUCH);
    assert(enchant::max_level(enchant::ENCH_SHARPNESS) == 5);
    assert(enchant::max_level(enchant::ENCH_SILK_TOUCH) == 1);

    // Vanilla formulas: Sharpness V = +3.0, Efficiency V = +26.0, Protection IV = 4 EPF, Feather Falling IV = 12 EPF
    assert(abs(enchant::sharpness_bonus(5) - 3.0) < 0.0001);
    assert(abs(enchant::sharpness_bonus(1) - 1.0) < 0.0001);
    assert(enchant::sharpness_bonus(0) == 0.0);
    assert(abs(enchant::efficiency_bonus(5) - 26.0) < 0.0001);
    assert(enchant::protection_epf(4) == 4 && enchant::protection_epf(6) == 4);
    assert(enchant::feather_falling_epf(4) == 12);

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
