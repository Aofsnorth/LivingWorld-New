// Area 07 deterministic tests: Java 26.3 item durability, Unbreaking & Mending,
// full 43-enchantment registry & mutual exclusions, vanilla XP level curve & orb splitting,
// item entity merging (0.5b), pickup delay (10/40t), 6000t despawn, fire/lava netherite immunity,
// and Fortune / Silk Touch / Looting loot evaluation.

import std;
import math;
import lw from "../src";
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.enchant;
import lw.gameplay.experience;
import lw.gameplay.loot;
import lw.entity.drops;
import lw.world.world;

fn test_item_durability_and_repair() {
    assert(item::count() == 1658);

    // Tiered tool durabilities: wood=59, stone=131, iron=250, gold=32, diamond=1561, netherite=2031
    assert(item::max_durability(item::ITEM_WOODEN_PICKAXE) == 59);
    assert(item::max_durability(item::ITEM_STONE_PICKAXE) == 131);
    assert(item::max_durability(item::ITEM_IRON_PICKAXE) == 250);
    assert(item::max_durability(item::id_by_name("minecraft:golden_pickaxe")) == 32);
    assert(item::max_durability(item::ITEM_DIAMOND_PICKAXE) == 1561);
    assert(item::max_durability(item::id_by_name("minecraft:netherite_pickaxe")) == 2031);
    assert(item::max_durability(item::ITEM_STONE) == 0);
    assert(!item::is_damageable(item::ITEM_STONE));
    assert(item::is_damageable(item::ITEM_DIAMOND_SWORD));

    // Armor durabilities
    assert(item::max_durability(item::ITEM_DIAMOND_HELMET) == 363);
    assert(item::max_durability(item::ITEM_DIAMOND_CHESTPLATE) == 528);
    assert(item::max_durability(item::ITEM_DIAMOND_LEGGINGS) == 495);
    assert(item::max_durability(item::ITEM_DIAMOND_BOOTS) == 429);
    assert(item::max_durability(item::id_by_name("minecraft:netherite_chestplate")) == 592);

    // Fire resistance (netherite & ancient debris immune; diamond/iron vulnerable)
    assert(item::is_fire_resistant(item::id_by_name("minecraft:netherite_sword")));
    assert(item::is_fire_resistant(item::id_by_name("minecraft:netherite_ingot")));
    assert(item::is_fire_resistant(item::id_by_name("minecraft:ancient_debris")));
    assert(!item::is_fire_resistant(item::ITEM_DIAMOND_SWORD));
    assert(!item::is_fire_resistant(item::ITEM_COBBLESTONE));

    // Exact Unbreaking analytical probabilities
    assert(abs(item::unbreaking_damage_chance(0, false) - 1.0) < 0.0001);
    assert(abs(item::unbreaking_damage_chance(1, false) - 0.5) < 0.0001);
    assert(abs(item::unbreaking_damage_chance(3, false) - 0.25) < 0.0001);
    assert(abs(item::unbreaking_damage_chance(1, true) - 0.8) < 0.0001);
    assert(abs(item::unbreaking_damage_chance(3, true) - 0.7) < 0.0001);

    // Deterministic damage_stack + break at max durability
    var r = rng { 42 };
    var gold_pick = item::ItemStack { item_id: item::id_by_name("minecraft:golden_pickaxe"), count: 1, durability: 0 };
    assert(!item::damage_stack(gold_pick, 31, 0, r));
    assert(gold_pick.durability == 31);
    assert(item::damage_stack(gold_pick, 1, 0, r));
    assert(item::is_empty(gold_pick));

    // Unbreaking III significantly reduces tool durability wear over 1000 hits (~25% expected)
    var dia_pick = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 0 };
    assert(!item::damage_stack(dia_pick, 1000, 3, r));
    assert(dia_pick.durability > 180 && dia_pick.durability < 330);

    // Mending repairs 2 durability per 1 XP and returns leftover XP
    var worn = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 10 };
    let rem1 = item::repair_with_mending(worn, 3);
    assert(worn.durability == 4);
    assert(rem1 == 0);
    let rem2 = item::repair_with_mending(worn, 5);
    assert(worn.durability == 0);
    assert(rem2 == 3);
}

fn test_enchantment_registry_and_formulas() {
    // Full Java 26.3 enchantment registry (43 enchantments)
    assert(enchant::count() == 43);
    for id in 1..44 {
        let eid = id as u8;
        let nm = enchant::name_by_id(eid);
        assert(nm.len > 0);
        assert(enchant::id_by_name(nm) == eid);
        assert(enchant::max_level(eid) >= 1 && enchant::max_level(eid) <= 5);
    }

    // Spot-check newly added 26.3 enchantments & max levels
    assert(enchant::id_by_name("minecraft:lunge") == enchant::ENCH_LUNGE);
    assert(enchant::max_level(enchant::ENCH_LUNGE) == 3);
    assert(enchant::max_level(enchant::ENCH_DENSITY) == 5);
    assert(enchant::max_level(enchant::ENCH_BREACH) == 4);
    assert(enchant::max_level(enchant::ENCH_WIND_BURST) == 3);
    assert(enchant::max_level(enchant::ENCH_PIERCING) == 4);
    assert(enchant::max_level(enchant::ENCH_MULTISHOT) == 1);
    assert(enchant::max_level(enchant::ENCH_FROST_WALKER) == 2);
    assert(enchant::max_level(enchant::ENCH_SWIFT_SNEAK) == 3);

    // Vanilla mutual exclusions
    assert(!enchant::are_compatible(enchant::ENCH_SILK_TOUCH, enchant::ENCH_FORTUNE));
    assert(!enchant::are_compatible(enchant::ENCH_SHARPNESS, enchant::ENCH_SMITE));
    assert(!enchant::are_compatible(enchant::ENCH_DENSITY, enchant::ENCH_BREACH));
    assert(!enchant::are_compatible(enchant::ENCH_SHARPNESS, enchant::ENCH_IMPALING));
    assert(!enchant::are_compatible(enchant::ENCH_PROTECTION, enchant::ENCH_BLAST_PROTECTION));
    assert(!enchant::are_compatible(enchant::ENCH_INFINITY, enchant::ENCH_MENDING));
    assert(!enchant::are_compatible(enchant::ENCH_DEPTH_STRIDER, enchant::ENCH_FROST_WALKER));
    assert(!enchant::are_compatible(enchant::ENCH_MULTISHOT, enchant::ENCH_PIERCING));
    assert(!enchant::are_compatible(enchant::ENCH_RIPTIDE, enchant::ENCH_LOYALTY));
    assert(!enchant::are_compatible(enchant::ENCH_RIPTIDE, enchant::ENCH_CHANNELING));
    assert(enchant::are_compatible(enchant::ENCH_LOYALTY, enchant::ENCH_CHANNELING));
    assert(enchant::are_compatible(enchant::ENCH_SHARPNESS, enchant::ENCH_LOOTING));

    // EnchantSet enforces mutual exclusions & max level clamping
    var es = enchant::EnchantSet {};
    assert(enchant::set_enchant(es, enchant::ENCH_SHARPNESS, 10));
    assert(enchant::get_level(es, enchant::ENCH_SHARPNESS) == 5);
    assert(!enchant::set_enchant(es, enchant::ENCH_SMITE, 3));
    assert(enchant::set_enchant(es, enchant::ENCH_LOOTING, 3));
    assert(enchant::enchant_count(es) == 2);

    // Core vanilla formulas: Sharpness, Efficiency, Protection EPF, Fortune, Looting
    assert(abs(enchant::sharpness_bonus(1) - 1.0) < 0.0001);
    assert(abs(enchant::sharpness_bonus(5) - 3.0) < 0.0001);
    assert(abs(enchant::efficiency_bonus(5) - 26.0) < 0.0001);
    assert(enchant::protection_epf(4) == 4);
    assert(abs(enchant::apply_epf_reduction(100.0, 20) - 20.0) < 0.0001);

    var r = rng { 1337 };
    var max_mult: i32 = 1;
    for _ in 200 {
        let m = enchant::fortune_ore_multiplier(3, r);
        assert(m >= 1 && m <= 4);
        if m > max_mult { max_mult = m; }
    }
    assert(max_mult == 4);

    assert(enchant::looting_rare_chance_bps(250, 3) == 550);
    var max_looting: i32 = 0;
    for _ in 100 {
        let b = enchant::looting_bonus_count(3, r);
        assert(b >= 0 && b <= 3);
        if b > max_looting { max_looting = b; }
    }
    assert(max_looting == 3);
}

fn test_experience_curve_and_orbs() {
    // Exact vanilla XP-to-next-level curve
    assert(experience::xp_to_next_level(0) == 7);
    assert(experience::xp_to_next_level(15) == 37);
    assert(experience::xp_to_next_level(16) == 42);
    assert(experience::xp_to_next_level(30) == 112);
    assert(experience::xp_to_next_level(31) == 121);
    assert(experience::xp_to_next_level(40) == 202);

    // Exact cumulative totals match sum of xp_to_next_level
    var acc: i32 = 0;
    for lvl in 50 {
        let lv = lvl as i32;
        assert(experience::total_xp_for_level(lv) == acc);
        let st = experience::state_from_total_xp(acc);
        assert(st.level == lv);
        acc += experience::xp_to_next_level(lv);
    }

    // Orb splitting sums exactly to total and uses vanilla thresholds
    let orbs = experience::split_into_orbs(1395);
    var sum: i32 = 0;
    for o in orbs {
        assert(o > 0);
        sum += o;
    }
    assert(sum == 1395);
    assert(orbs[0] == 1237);

    // Orb pickup with Mending (2 durability per 1 XP)
    let base_xp = experience::State {};
    let st_after, repaired = experience::pickup_xp(base_xp, 10, 8);
    assert(repaired == 8);
    assert(st_after.total_xp == 6);
    assert(experience::death_xp_drop(5) == 35);
    assert(experience::death_xp_drop(30) == 100);
}

fn test_drops_merge_delay_despawn_and_fire_immunity() {
    var st = drops::Store {};

    // Stack merging within 0.5 blocks (and NOT merging beyond 0.5 blocks)
    let id1 = drops::spawn(st, 10.0, 64.0, 10.0, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4 });
    let id2 = drops::spawn(st, 10.4, 64.0, 10.0, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 6 });
    assert(id1 == id2);
    assert(drops::active_count(st) == 1);
    let idx1 = drops::find_drop(st, id1);
    assert(idx1 >= 0 && st.items[idx1].stack.count == 10);

    // Beyond 0.5 blocks (0.8 blocks away) must NOT merge
    let id3 = drops::spawn(st, 10.8, 64.0, 10.0, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 5 });
    assert(id3 != id1);
    assert(drops::active_count(st) == 2);

    // Pickup delay: 10 ticks default, 40 ticks player-thrown
    var st2 = drops::Store {};
    let d_def = drops::spawn(st2, 0.0, 64.0, 0.0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 });
    let d_thr = drops::spawn_from_player(st2, 5.0, 64.0, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_APPLE, count: 1 });
    assert(st2.items[drops::find_drop(st2, d_def)].pickup_delay == 10);
    assert(st2.items[drops::find_drop(st2, d_thr)].pickup_delay == 40);

    // Cannot pick up before 10 ticks, can pick up after 10 ticks
    let _, ok_early = drops::try_pickup(st2, 0.0, 64.0, 0.0);
    assert(!ok_early);
    for _ in 10 { drops::tick(st2); }
    let d_idx = drops::find_drop(st2, d_def);
    assert(d_idx >= 0);
    let dx = st2.items[d_idx].x;
    let dy = st2.items[d_idx].y;
    let dz = st2.items[d_idx].z;
    let got, ok_now = drops::try_pickup(st2, dx, dy, dz);
    assert(ok_now && got.item_id == item::ITEM_DIAMOND);

    // 6000-tick despawn
    var st3 = drops::Store {};
    let d_old = drops::spawn_with_vel(st3, 0.0, 100.0, 0.0, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_STICK, count: 1 }, 0);
    let i_old = drops::find_drop(st3, d_old);
    st3.items[i_old].age_ticks = 5999;
    drops::tick(st3);
    assert(drops::find_drop(st3, d_old) < 0);

    // Fire/lava destruction: non-netherite burns, netherite & ancient debris survive
    var st4 = drops::Store {};
    let d_dia = drops::spawn_with_vel(st4, 0.5, 65.0, 0.5, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1 }, 0);
    let d_neth = drops::spawn_with_vel(st4, 2.5, 65.0, 0.5, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::id_by_name("minecraft:netherite_sword"), count: 1 }, 0);
    assert(drops::apply_fire_damage(st4, d_dia));
    assert(!drops::apply_fire_damage(st4, d_neth));
    assert(drops::find_drop(st4, d_dia) < 0);
    assert(drops::find_drop(st4, d_neth) >= 0);

    // World-tick lava destruction with netherite immunity
    var w = world::World {};
    let lava_blk = blocks::id_by_name("minecraft:lava");
    world::set_block(w, 0, 64, 0, blocks::STONE);
    world::set_block(w, 0, 65, 0, lava_blk);
    world::set_block(w, 2, 64, 0, blocks::STONE);
    world::set_block(w, 2, 65, 0, lava_blk);
    var st5 = drops::Store {};
    let w_iron = drops::spawn_with_vel(st5, 0.5, 65.2, 0.5, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::ITEM_IRON_INGOT, count: 1 }, 0);
    let w_neth = drops::spawn_with_vel(st5, 2.5, 65.2, 0.5, 0.0, 0.0, 0.0, item::ItemStack { item_id: item::id_by_name("minecraft:netherite_ingot"), count: 1 }, 0);
    drops::tick_world(st5, w);
    assert(drops::find_drop(st5, w_iron) < 0);
    assert(drops::find_drop(st5, w_neth) >= 0);

    // XP orb splitting via drops::spawn_xp_split
    var st6 = drops::Store {};
    let n_orbs = drops::spawn_xp_split(st6, 2500, 0.0, 64.0, 0.0);
    assert(n_orbs >= 2);
    assert(drops::active_orb_count(st6) == n_orbs);
}

fn test_loot_fortune_silk_touch_looting() {
    var r = rng { 2026 };
    let diamond_ore = blocks::id_by_name("minecraft:diamond_ore");
    let diamond_ore_item = item::id_by_name("minecraft:diamond_ore");

    // Silk Touch yields diamond_ore block itself with 0 XP
    let silk = loot::eval_block_loot(diamond_ore, true, 0, r);
    assert(silk.stack.item_id == diamond_ore_item && silk.stack.count == 1);
    assert(silk.xp == 0);

    // Fortune III increases diamond ore drops beyond 1 over deterministic trials
    var saw_multi = false;
    for _ in 64 {
        let drop = loot::eval_block_loot(diamond_ore, false, 3, r);
        assert(drop.stack.item_id == item::ITEM_DIAMOND);
        assert(drop.stack.count >= 1 && drop.stack.count <= 4);
        if drop.stack.count > 1 { saw_multi = true; }
    }
    assert(saw_multi);

    // Looting III increases total mob drops over deterministic trials (e.g. Cow leather/beef)
    var r0 = rng { 777 };
    var r3 = rng { 777 };
    var total_l0: i32 = 0;
    var total_l3: i32 = 0;
    for _ in 100 {
        var d0: item::ItemStack[>..] = [];
        let _ = loot::eval_mob_loot_all_with_looting(0, 0, r0, d0);
        for s in d0 { total_l0 += s.count; }

        var d3: item::ItemStack[>..] = [];
        let _ = loot::eval_mob_loot_all_with_looting(0, 3, r3, d3);
        for s in d3 { total_l3 += s.count; }
    }
    assert(total_l3 > total_l0);
}

fn test_vp_w4_odd_durability_mending_xp_consumption() {
    // 1. item::repair_with_mending uses floor division (repaired / 2) for XP consumed
    var dmg1 = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 1 };
    let rem_d1 = item::repair_with_mending(dmg1, 1);
    assert(dmg1.durability == 0 && rem_d1 == 1);

    var dmg3 = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 3 };
    let rem_d3 = item::repair_with_mending(dmg3, 2);
    assert(dmg3.durability == 0 && rem_d3 == 1);

    var dmg5_hi = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 5 };
    let rem_d5_hi = item::repair_with_mending(dmg5_hi, 5);
    assert(dmg5_hi.durability == 0 && rem_d5_hi == 3);

    var dmg5_lo = item::ItemStack { item_id: item::ITEM_DIAMOND_PICKAXE, count: 1, durability: 5 };
    let rem_d5_lo = item::repair_with_mending(dmg5_lo, 2);
    assert(dmg5_lo.durability == 1 && rem_d5_lo == 0);

    // 2. experience::pickup_xp odd-durability floor division (repaired / 2)
    let base = experience::State {};
    let s1, rep1 = experience::pickup_xp(base, 1, 1);
    assert(rep1 == 1 && s1.total_xp == 1);

    let s2, rep2 = experience::pickup_xp(base, 2, 3);
    assert(rep2 == 3 && s2.total_xp == 1);

    let s3, rep3 = experience::pickup_xp(base, 3, 5);
    assert(rep3 == 5 && s3.total_xp == 1);

    let s4, rep4 = experience::pickup_xp(base, 2, 5);
    assert(rep4 == 4 && s4.total_xp == 0);

    // 3. experience::pickup_xp_mending_slots multi-slot odd-durability cascade
    //    Three 1-damage slots repaired by a single 1 XP orb: each consumes 1 / 2 = 0 XP,
    //    repairing all 3 slots and leaving 1 XP for the player.
    var slots_ones: i32[>..] = [1, 1, 1];
    let sm1, rep_m1 = experience::pickup_xp_mending_slots(base, 1, slots_ones, 12345);
    assert(rep_m1 == 3 && sm1.total_xp == 1);
    assert(slots_ones[0] == 0 && slots_ones[1] == 0 && slots_ones[2] == 0);

    //    Slots [3, 1] with 2 XP: total repaired == 4, XP consumed == (3/2) + (1/2) == 1, leftover == 1.
    var slots_mix: i32[>..] = [3, 1];
    let sm2, rep_m2 = experience::pickup_xp_mending_slots(base, 2, slots_mix, 98765);
    assert(rep_m2 == 4 && sm2.total_xp == 1);
    assert(slots_mix[0] == 0 && slots_mix[1] == 0);
}

fn run_all() {
    print("=== Area 07 Items/Enchants/XP/Loot/Drops Tests ===");
    test_item_durability_and_repair();
    test_enchantment_registry_and_formulas();
    test_experience_curve_and_orbs();
    test_drops_merge_delay_despawn_and_fire_immunity();
    test_loot_fortune_silk_touch_looting();
    test_vp_w4_odd_durability_mending_xp_consumption();
    print("=== AREA 07 TESTS PASSED ===");
}

fn main() {
    run_all();
}
