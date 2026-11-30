// Area 09 deterministic tests: Villagers (13 professions, workstations, 5 tiers,
// 26.3 Abandoned Camp Explorer Maps, 2x/day restock, demand & gossip pricing),
// Raids (Raid Omen, Easy/Normal/Hard wave counts, 5 raider kinds, victory/defeat),
// Piglins (bartering loot table, gold armor neutrality, gold/chest aggro),
// Bosses (Ender Dragon & Wither full lifecycle).

import std;
import lw from "../src";
import lw.gameplay.item;
import lw.entity.villager;
import lw.entity.raid;
import lw.entity.piglin;
import lw.entity.boss;

fn run_all() {
    test_villager_professions_and_workstations();
    test_villager_5_tiers_trades_and_explorer_maps();
    test_villager_restock_demand_and_gossip();
    test_raid_omen_waves_composition_victory_and_defeat();
    test_piglin_barter_gold_armor_and_aggro();
    test_ender_dragon_crystals_phases_and_rewards();
    test_wither_invuln_skulls_armor_and_nether_star();
    test_mb7_nether_mobs_brute_zombify_and_repellents();
    test_mb8_end_mobs_elder_guardian_shulker_endermite();
    test_mb9_villager_schedule_gossip_decay_breeding_and_curing();
    print("[PASS] test_area09_villagers_bosses");
}

fn main() {
    run_all();
}

fn test_villager_professions_and_workstations() {
    let workstations: const u8[:][13] = [
        "blast_furnace", "smoker", "cartography_table", "brewing_stand",
        "composter", "barrel", "fletching_table", "cauldron",
        "lectern", "stonecutter", "loom", "smithing_table", "grindstone",
    ];
    for i in villager::PROFESSION_COUNT {
        let p = villager::profession_for_workstation(workstations[i]);
        assert(villager::is_job_profession(p));
        assert(villager::workstation_block_name(p) == workstations[i]);
    }
    assert(villager::profession_for_workstation("minecraft:cartography_table") == villager::Profession.Cartographer);
    assert(villager::profession_for_workstation("stone") == villager::Profession.Unemployed);

    // Nitwit cannot claim workstation.
    var nitwit = villager::make_villager(1, 0.0, 64.0, 0.0, true);
    assert(!villager::claim_workstation(nitwit, 1, 64, 0, "composter"));
    assert(nitwit.profession == villager::Profession.Nitwit);

    // Unemployed villager claims workstation, then releases before trading -> reverts to Unemployed.
    var v = villager::make_villager(2, 0.0, 64.0, 0.0, false);
    assert(villager::claim_workstation(v, 1, 64, 0, "composter"));
    assert(v.profession == villager::Profession.Farmer);
    assert(v.has_workstation && v.offers.len == 2);
    villager::release_workstation(v);
    assert(!v.has_workstation && v.profession == villager::Profession.Unemployed && v.offers.len == 0);

    // Once traded (xp > 0), profession is locked even if workstation is broken.
    assert(villager::claim_workstation(v, 1, 64, 0, "lectern"));
    assert(v.profession == villager::Profession.Librarian);
    let tr = villager::execute_trade(v, 0, 100, 0);
    assert(tr.ok && v.xp > 0);
    villager::release_workstation(v);
    assert(v.profession == villager::Profession.Librarian);
    assert(!villager::claim_workstation(v, 2, 64, 0, "composter"));
    assert(villager::claim_workstation(v, 2, 64, 0, "lectern"));
}

fn test_villager_5_tiers_trades_and_explorer_maps() {
    assert(villager::tier_xp_threshold(1) == 0);
    assert(villager::tier_xp_threshold(2) == 10);
    assert(villager::tier_xp_threshold(3) == 70);
    assert(villager::tier_xp_threshold(4) == 150);
    assert(villager::tier_xp_threshold(5) == 250);
    assert(villager::tier_name(1) == "Novice");
    assert(villager::tier_name(5) == "Master");

    // Cartographer levels up Novice -> Master and exposes 26.3 Abandoned Camp Explorer Map.
    var cart = villager::make_villager(10, 0.5, 64.0, 0.5, false);
    assert(villager::claim_workstation(cart, 0, 64, 0, "cartography_table"));
    assert(cart.tier == 1 && cart.offers.len == 2);

    // 5 paper trades (2 XP each = 10 XP) -> Apprentice (tier 2)
    var leveled_to_2 = false;
    for _ in 5 {
        let r = villager::execute_trade(cart, 0, 42, 0);
        assert(r.ok);
        if r.leveled_up { leveled_to_2 = true; }
    }
    assert(leveled_to_2 && cart.tier == 2 && cart.offers.len == 4);

    // Verify 26.3 Abandoned Camp Explorer Map at Apprentice tier (offer index 3).
    assert(cart.offers[3].map_target == villager::ExplorerMapTarget.AbandonedCamp);
    assert(villager::explorer_map_target_name(cart.offers[3].map_target) == "minecraft:abandoned_camp");
    assert(cart.offers[3].buy_b_count == 1);
    let map_trade = villager::execute_trade(cart, 3, 42, 0);
    assert(map_trade.ok && map_trade.map_target == villager::ExplorerMapTarget.AbandonedCamp);

    // Trade glass_pane (10 XP each) to reach Journeyman (70 XP).
    for _ in 6 {
        let r = villager::execute_trade(cart, 2, 42, 0);
        assert(r.ok);
    }
    assert(cart.tier == 3 && cart.offers.len == 6);
    assert(cart.offers[5].map_target == villager::ExplorerMapTarget.OceanMonument);

    // Trade compass (20 XP each) to reach Expert (150 XP).
    for _ in 4 {
        let r = villager::execute_trade(cart, 4, 42, 0);
        assert(r.ok);
    }
    assert(cart.tier == 4 && cart.offers.len == 8);
    assert(cart.offers[7].map_target == villager::ExplorerMapTarget.WoodlandMansion);

    // Trade item_frame (15 XP each) to reach Master (250 XP).
    for _ in 7 {
        let r = villager::execute_trade(cart, 6, 42, 0);
        assert(r.ok);
    }
    assert(cart.tier == 5 && cart.offers.len == 10);
    assert(cart.offers[8].map_target == villager::ExplorerMapTarget.TrialChambers);

    // Verify all 13 professions populate valid non-air items across all 5 tiers.
    let workstations: const u8[:][13] = [
        "blast_furnace", "smoker", "cartography_table", "brewing_stand",
        "composter", "barrel", "fletching_table", "cauldron",
        "lectern", "stonecutter", "loom", "smithing_table", "grindstone",
    ];
    for i in villager::PROFESSION_COUNT {
        var tv = villager::make_villager(100 + i, 0.0, 64.0, 0.0, false);
        assert(villager::claim_workstation(tv, 0, 64, 0, workstations[i]));
        villager::unlock_tier_offers(tv, 2);
        villager::unlock_tier_offers(tv, 3);
        villager::unlock_tier_offers(tv, 4);
        villager::unlock_tier_offers(tv, 5);
        assert(tv.offers.len == 10);
        for off in tv.offers {
            assert(off.buy_a_item != item::ITEM_AIR);
            assert(off.sell_item != item::ITEM_AIR);
            assert(off.buy_a_count >= 1 && off.sell_count >= 1);
        }
    }
}

fn test_villager_restock_demand_and_gossip() {
    var v = villager::make_villager(20, 0.5, 64.0, 0.5, false);
    assert(villager::claim_workstation(v, 0, 64, 0, "composter"));
    let base_cost = v.offers[0].buy_a_count; // 20 wheat
    let max_uses = v.offers[0].max_uses;     // 16

    // Exhaust offer 0 completely.
    for _ in max_uses {
        let r = villager::execute_trade(v, 0, 7, 0);
        assert(r.ok);
    }
    assert(!villager::execute_trade(v, 0, 7, 0).ok);

    // Restock blocked outside working hours (tick 1000, tick 12000) or out of range.
    assert(!villager::try_restock(v, 1000));
    assert(!villager::try_restock(v, 12000));
    v.x = 20.0;
    assert(!villager::try_restock(v, 3000));
    v.x = 0.5;

    // Restock #1 on Day 0 at tick 2500 succeeds; demand rises because uses == max_uses.
    assert(villager::try_restock(v, 2500));
    assert(v.restocks_today == 1 && v.offers[0].uses == 0 && v.offers[0].demand == max_uses);
    let raised_cost = villager::effective_buy_a_cost(v.offers[0], 0, 0);
    assert(raised_cost > base_cost);

    // Exhaust again; cooldown blocks restock at tick 3500 (<2400 ticks), succeeds at tick 5500 (#2).
    for _ in max_uses {
        assert(villager::execute_trade(v, 0, 7, 0).ok);
    }
    assert(!villager::try_restock(v, 3500));
    assert(villager::try_restock(v, 5500));
    assert(v.restocks_today == 2);

    // 3rd restock on Day 0 is blocked (max 2x/day).
    assert(villager::execute_trade(v, 0, 7, 0).ok);
    assert(!villager::try_restock(v, 8500));

    // Next day (Day 1, tick 26500) resets daily counter and allows restock.
    assert(villager::try_restock(v, 26500));
    assert(v.restocks_today == 1);

    // Gossip reputation & Hero of the Village modifiers.
    var gv = villager::make_villager(21, 0.5, 64.0, 0.5, false);
    assert(villager::claim_workstation(gv, 0, 64, 0, "composter"));
    let normal_price = villager::effective_buy_a_cost(gv.offers[0], 0, 0);
    villager::add_gossip(gv, 99, villager::GossipKind.MajorPositive, 20); // +100 rep
    let rep_pos = villager::reputation_for(gv, 99);
    assert(rep_pos == 100);
    let cured_price = villager::effective_buy_a_cost(gv.offers[0], rep_pos, 0);
    assert(cured_price < normal_price);

    let hero_price = villager::effective_buy_a_cost(gv.offers[0], rep_pos, 3);
    assert(hero_price < cured_price && hero_price >= 1);

    villager::add_gossip(gv, 88, villager::GossipKind.MajorNegative, 20); // -100 rep
    let rep_neg = villager::reputation_for(gv, 88);
    assert(rep_neg == -100);
    let penalty_price = villager::effective_buy_a_cost(gv.offers[0], rep_neg, 0);
    assert(penalty_price > normal_price);
}

fn test_raid_omen_waves_composition_victory_and_defeat() {
    // Difficulty wave counts: Easy=3, Normal=5, Hard=7 (+1 bonus wave when omen > 1).
    assert(raid::base_waves_for_difficulty(raid::DIFFICULTY_PEACEFUL) == 0);
    assert(raid::base_waves_for_difficulty(raid::DIFFICULTY_EASY) == 3);
    assert(raid::base_waves_for_difficulty(raid::DIFFICULTY_NORMAL) == 5);
    assert(raid::base_waves_for_difficulty(raid::DIFFICULTY_HARD) == 7);
    assert(raid::total_waves_for(raid::DIFFICULTY_EASY, 1) == 3);
    assert(raid::total_waves_for(raid::DIFFICULTY_EASY, 2) == 4);
    assert(raid::total_waves_for(raid::DIFFICULTY_NORMAL, 1) == 5);
    assert(raid::total_waves_for(raid::DIFFICULTY_HARD, 1) == 7);
    assert(raid::total_waves_for(raid::DIFFICULTY_HARD, 5) == 8);

    // Verify all 5 raider kinds appear across waves 1..7.
    let w1 = raid::wave_composition(1, false, raid::DIFFICULTY_HARD);
    let w2 = raid::wave_composition(2, false, raid::DIFFICULTY_HARD);
    let w3 = raid::wave_composition(3, false, raid::DIFFICULTY_HARD);
    let w4 = raid::wave_composition(4, false, raid::DIFFICULTY_HARD);
    let w5 = raid::wave_composition(5, false, raid::DIFFICULTY_HARD);
    let w7 = raid::wave_composition(7, false, raid::DIFFICULTY_HARD);
    assert(w1.pillagers == 4 && w2.vindicators == 2 && w3.ravagers == 1 && w4.witches == 3 && w5.evokers == 1);
    assert(w7.ravagers == 2 && w7.evokers == 2 && w7.witches == 1);
    assert(raid::raider_max_hp(raid::RaiderKind.Ravager) == 100.0);
    assert(raid::raider_max_hp(raid::RaiderKind.Witch) == 26.0);

    var mgr = raid::RaidManager {};
    // Peaceful, zero omen, or out-of-range player must not trigger.
    assert(raid::try_trigger_raid_omen(mgr, 1, 0.0, 64.0, 0.0, 1, 0.0, 64.0, 0.0, 5, raid::DIFFICULTY_PEACEFUL) < 0);
    assert(raid::try_trigger_raid_omen(mgr, 1, 0.0, 64.0, 0.0, 0, 0.0, 64.0, 0.0, 5, raid::DIFFICULTY_EASY) < 0);
    assert(raid::try_trigger_raid_omen(mgr, 1, 100.0, 64.0, 0.0, 1, 0.0, 64.0, 0.0, 5, raid::DIFFICULTY_EASY) < 0);

    // Valid Raid Omen trigger near village (Easy, Omen 1 -> 3 waves).
    let ridx = raid::try_trigger_raid_omen(mgr, 101, 10.0, 64.0, 5.0, 1, 0.0, 64.0, 0.0, 4, raid::DIFFICULTY_EASY);
    assert(ridx >= 0);
    assert(mgr.raids[ridx].status == raid::RaidStatus.OmenCountdown);
    assert(mgr.raids[ridx].omen_ticks_left == raid::RAID_OMEN_TICKS);

    // Advance 600 ticks -> transitions to Ongoing and spawns Wave 1.
    for _ in raid::RAID_OMEN_TICKS {
        raid::tick_raid(mgr.raids[ridx], 4);
    }
    assert(mgr.raids[ridx].status == raid::RaidStatus.Ongoing);
    assert(mgr.raids[ridx].current_wave == 1 && raid::alive_raiders_count(mgr.raids[ridx]) == 3);
    assert(raid::boss_bar_progress(mgr.raids[ridx]) == 1.0);

    // Clear all 3 waves.
    for wave_i in 3 {
        let _ = wave_i;
        let cnt = mgr.raids[ridx].raiders.len;
        for m in cnt {
            assert(raid::damage_raider(mgr.raids[ridx], m as i32, 101, 200.0));
        }
        assert(raid::alive_raiders_count(mgr.raids[ridx]) == 0);
        // Tick through wave prep or victory check.
        for _ in (raid::WAVE_PREP_TICKS + 1) {
            raid::tick_raid(mgr.raids[ridx], 4);
            if mgr.raids[ridx].status == raid::RaidStatus.Victory { break; }
            if raid::alive_raiders_count(mgr.raids[ridx]) > 0 { break; }
        }
    }
    assert(mgr.raids[ridx].status == raid::RaidStatus.Victory);
    assert(mgr.raids[ridx].hero_awarded && mgr.raids[ridx].hero_level == 1);
    assert(mgr.raids[ridx].hero_duration_ticks == raid::HERO_EFFECT_DURATION_TICKS);
    assert(raid::is_hero_of_village(mgr.raids[ridx], 101));

    // Defeat condition: all villagers lost -> immediate Defeat.
    let didx = raid::try_trigger_raid_omen(mgr, 202, 0.0, 64.0, 0.0, 2, 0.0, 64.0, 0.0, 2, raid::DIFFICULTY_NORMAL);
    assert(didx >= 0 && mgr.raids[didx].total_waves == 6);
    raid::tick_raid(mgr.raids[didx], 0);
    assert(mgr.raids[didx].status == raid::RaidStatus.Defeat);
    assert(!mgr.raids[didx].hero_awarded);
}

fn test_piglin_barter_gold_armor_and_aggro() {
    // Deterministic bartering distribution check across 1000 rolls.
    var r1 = rng { 12345 };
    var r2 = rng { 12345 };
    var seen_pearl = false;
    var seen_obsidian = false;
    var seen_crying = false;
    var seen_fire_res = false;
    var seen_quartz = false;
    var seen_gravel = false;
    var seen_soul_sand = false;

    for _ in 1000 {
        let a = piglin::roll_barter_loot(r1);
        let b = piglin::roll_barter_loot(r2);
        assert(a.item_id == b.item_id && a.count == b.count);
        assert(a.item_id != item::ITEM_AIR && a.count >= 1);
        if a.item_name == "ender_pearl" { seen_pearl = true; }
        if a.item_name == "obsidian" { seen_obsidian = true; }
        if a.item_name == "crying_obsidian" { seen_crying = true; }
        if a.is_fire_resistance { seen_fire_res = true; }
        if a.item_name == "quartz" { seen_quartz = true; }
        if a.item_name == "gravel" { seen_gravel = true; }
        if a.item_name == "soul_sand" { seen_soul_sand = true; }
    }
    assert(seen_pearl && seen_obsidian && seen_crying && seen_fire_res && seen_quartz && seen_gravel && seen_soul_sand);

    // Gold armor neutrality checks.
    let g_boots = piglin::resolve_item("golden_boots");
    assert(piglin::is_gold_armor_item(g_boots));
    assert(piglin::is_wearing_gold_armor(0, 0, 0, g_boots));
    assert(!piglin::is_wearing_gold_armor(0, item::ITEM_DIAMOND_CHESTPLATE, 0, 0));

    var p = piglin::make_piglin(1, 0.0, 64.0, 0.0, false);
    assert(piglin::is_hostile_to_player(p, 50, false));
    assert(!piglin::is_hostile_to_player(p, 50, true));

    // Baby piglins are never hostile and cannot barter.
    var baby = piglin::make_piglin(2, 0.0, 64.0, 0.0, true);
    assert(!piglin::is_hostile_to_player(baby, 50, false));
    assert(!piglin::give_gold_ingot(baby, item::ITEM_GOLD_INGOT));

    // Bartering lifecycle: give gold ingot -> admire 120 ticks -> emit barter drop.
    assert(!piglin::give_gold_ingot(p, item::ITEM_IRON_INGOT));
    assert(piglin::give_gold_ingot(p, item::ITEM_GOLD_INGOT));
    var got_drop = false;
    var r3 = rng { 777 };
    for _ in piglin::ADMIRE_TICKS {
        let drop, ok = piglin::tick_piglin(p, r3);
        if ok {
            got_drop = true;
            assert(drop.item_id != item::ITEM_AIR && drop.count >= 1);
        }
    }
    assert(got_drop && p.barters_done == 1 && !p.admiring_gold);

    // Breaking gold block or opening chest within 16 blocks angers piglin even with gold armor.
    assert(!piglin::on_player_break_block(p, 50, 30.0, 64.0, 0.0, "gold_block")); // out of range
    assert(!piglin::is_hostile_to_player(p, 50, true));
    assert(piglin::on_player_break_block(p, 50, 5.0, 64.0, 0.0, "gold_block"));
    assert(piglin::is_hostile_to_player(p, 50, true));

    var p2 = piglin::make_piglin(3, 0.0, 64.0, 0.0, false);
    assert(piglin::on_player_open_container(p2, 60, 4.0, 64.0, 0.0, "chest"));
    assert(piglin::is_hostile_to_player(p2, 60, true));
    assert(piglin::is_guarded_container("red_shulker_box"));
    assert(piglin::is_guarded_gold_block("gilded_blackstone"));
}

fn test_ender_dragon_crystals_phases_and_rewards() {
    var d = boss::spawn_ender_dragon(false);
    assert(d.health == 200.0 && d.max_health == 200.0);
    assert(boss::alive_crystals_count(d) == 10);
    assert(d.phase == boss::DragonPhase.Circling);
    assert(!d.exit_portal_open && !d.dragon_egg_spawned);

    // Damage dragon, place near crystal 0, tick 10 times -> heals 1.0 HP.
    let dealt = boss::damage_dragon(d, 20.0, false);
    assert(dealt == 20.0 && d.health == 180.0);
    d.x = d.crystals[0].x;
    d.y = d.crystals[0].y + 5.0;
    d.z = d.crystals[0].z;
    var r = rng { 99 };
    for _ in boss::DRAGON_CRYSTAL_HEAL_INTERVAL {
        let _ = boss::tick_dragon(d, 0.0, 64.0, 0.0, true, r);
    }
    let linked_crystal = d.healing_crystal_idx;
    assert(linked_crystal >= 0 && d.health == 181.0);

    // Destroying the crystal healing the dragon deals 10.0 direct damage + returns power 6.0 explosion.
    let power = boss::destroy_crystal(d, linked_crystal);
    assert(power == boss::DRAGON_CRYSTAL_EXPLOSION);
    assert(boss::alive_crystals_count(d) == 9);
    assert(d.health == 171.0);

    // Perch phase: arrows bounce off, melee works, >= 50 damage triggers Takeoff.
    d.phase = boss::DragonPhase.Perching;
    d.phase_ticks = 0;
    d.perch_damage_taken = 0.0;
    assert(boss::damage_dragon(d, 10.0, true) == 0.0);
    assert(boss::damage_dragon(d, 50.0, false) == 50.0);
    assert(d.phase == boss::DragonPhase.Takeoff);

    // Strafing phase fires dragon fireball.
    d.phase = boss::DragonPhase.Strafing;
    d.phase_ticks = 0;
    var saw_fb = false;
    for _ in boss::DRAGON_STRAFE_TICKS {
        if boss::tick_dragon(d, 10.0, 64.0, 10.0, true, r) {
            saw_fb = true;
        }
    }
    assert(saw_fb && d.fireballs_fired == 1 && d.phase == boss::DragonPhase.Circling);

    // First kill: 200-tick dying sequence -> 12000 XP, exit portal open, dragon egg spawned.
    let _ = boss::damage_dragon(d, 500.0, false);
    assert(d.phase == boss::DragonPhase.Dying);
    for _ in boss::DRAGON_DEATH_TICKS {
        let _ = boss::tick_dragon(d, 0.0, 64.0, 0.0, false, r);
    }
    assert(!d.alive && d.phase == boss::DragonPhase.Dead);
    assert(d.xp_dropped == 12000 && d.exit_portal_open && d.dragon_egg_spawned);

    // Respawn with 4 crystals -> subsequent kill yields 500 XP and no second dragon egg.
    assert(!boss::respawn_ender_dragon(d, 3));
    assert(boss::respawn_ender_dragon(d, 4));
    assert(d.alive && d.health == 200.0 && boss::alive_crystals_count(d) == 10 && !d.exit_portal_open);
    let _ = boss::damage_dragon(d, 500.0, false);
    for _ in boss::DRAGON_DEATH_TICKS {
        let _ = boss::tick_dragon(d, 0.0, 64.0, 0.0, false, r);
    }
    assert(!d.alive && d.xp_dropped == 500 && d.exit_portal_open && !d.dragon_egg_spawned);
}

fn test_wither_invuln_skulls_armor_and_nether_star() {
    var w = boss::spawn_wither(0.0, 70.0, 0.0);
    assert(w.max_health == 300.0 && w.health == 100.0);
    assert(boss::is_wither_invulnerable(w));
    assert(boss::damage_wither(w, 50.0, false) == 0.0);

    // Tick 220 ticks of spawn invuln -> charges to 300 HP and triggers power-7 spawn explosion.
    var r = rng { 42 };
    var exploded = false;
    for _ in boss::WITHER_INVULN_TICKS {
        let _, _, did_exp = boss::tick_wither(w, 10.0, 64.0, 0.0, true, false, r);
        if did_exp { exploded = true; }
    }
    assert(exploded && w.spawn_exploded && !boss::is_wither_invulnerable(w));
    assert(w.health == 300.0);

    // Unobstructed target -> Black skull; obstructed target -> Blue skull (breaks obsidian).
    var fired_black = false;
    for _ in boss::WITHER_SKULL_COOLDOWN {
        let sk, fired, _ = boss::tick_wither(w, 10.0, 64.0, 0.0, true, false, r);
        if fired {
            fired_black = true;
            assert(sk.kind == boss::WitherSkullKind.Black && !sk.breaks_obsidian && sk.damage == 8.0);
        }
    }
    assert(fired_black);

    var fired_blue = false;
    for _ in boss::WITHER_SKULL_COOLDOWN {
        let sk, fired, _ = boss::tick_wither(w, 10.0, 64.0, 0.0, true, true, r);
        if fired {
            fired_blue = true;
            assert(sk.kind == boss::WitherSkullKind.Blue && sk.breaks_obsidian);
        }
    }
    assert(fired_blue);

    // Above half HP: projectiles deal damage.
    assert(!boss::is_wither_armored(w));
    assert(boss::damage_wither(w, 150.0, true) == 150.0);
    assert(w.health == 150.0 && boss::is_wither_armored(w));

    // At <= half HP (Wither Armor): projectiles are immune (0 damage), melee still works.
    assert(boss::damage_wither(w, 20.0, true) == 0.0);
    assert(boss::damage_wither(w, 150.0, false) == 150.0);
    assert(!w.alive && w.dropped_nether_star && w.nether_star_item_id != item::ITEM_AIR && w.xp_dropped == 50);
}

fn test_mb7_nether_mobs_brute_zombify_and_repellents() {
    assert(piglin::is_brute_hostile_to_player(true));
    assert(piglin::is_soul_fire_repellent("minecraft:soul_lantern"));
    assert(piglin::is_hoglin_repellent("minecraft:warped_fungus"));
    var zt: i32 = 0;
    var converted = false;
    for _ in 300 {
        if piglin::tick_nether_zombification(zt, false, false) { converted = true; }
    }
    assert(converted);
    assert(!piglin::tick_nether_zombification(zt, true, false));
    assert(!piglin::tick_nether_zombification(zt, false, true));
}

fn test_mb8_end_mobs_elder_guardian_shulker_endermite() {
    let wb = boss::spawn_wither_edition(0.0, 70.0, 0.0, true);
    assert(wb.max_health == 600.0);
    assert(boss::wither_skull_effect_ticks(1) == 0 && boss::wither_skull_effect_ticks(2) == 200 && boss::wither_skull_effect_ticks(3) == 800);

    var eg = boss::ElderGuardian { x: 0.0, y: 48.0, z: 0.0 };
    var cursed = false;
    for _ in 1200 {
        if boss::tick_elder_guardian_curse(eg, 30.0, 48.0, 0.0, true) { cursed = true; }
    }
    assert(cursed);

    var r = rng { 11 };
    var sh = boss::Shulker { peek: 0 };
    assert(boss::shulker_armor(sh) == 20.0);
    let dmg0, _ = boss::damage_shulker(sh, 10.0, true, false, 0, r);
    assert(dmg0 == 0.0);
    sh.peek = 100;
    assert(boss::shulker_armor(sh) == 0.0);
    let dmg1, dup = boss::damage_shulker(sh, 4.0, false, true, 0, r);
    assert(dmg1 == 4.0 && dup);

    var em = boss::Endermite {};
    var despawned = false;
    for _ in 2400 {
        if boss::tick_endermite(em) { despawned = true; }
    }
    assert(despawned && !em.alive);
}

fn test_mb9_villager_schedule_gossip_decay_breeding_and_curing() {
    assert(villager::activity_for_time(1000, false) == villager::VillagerActivity.Wander);
    assert(villager::activity_for_time(3000, false) == villager::VillagerActivity.Work);
    assert(villager::activity_for_time(3000, true) == villager::VillagerActivity.Wander);
    assert(villager::activity_for_time(9500, false) == villager::VillagerActivity.Gather);
    assert(villager::activity_for_time(15000, false) == villager::VillagerActivity.Sleep);

    var v = villager::make_villager(99, 0.0, 64.0, 0.0, false);
    villager::add_gossip(v, 7, villager::GossipKind.MajorPositive, 20);
    villager::add_gossip(v, 7, villager::GossipKind.MinorPositive, 10);
    villager::add_gossip(v, 7, villager::GossipKind.MinorNegative, 25);
    villager::decay_gossip(v);
    assert(v.gossip[0].major_positive == 20 && v.gossip[0].minor_positive == 9 && v.gossip[0].minor_negative == 5);

    assert(villager::villager_food_points(3, 0, 0, 0) == 12);
    assert(villager::can_breed_villagers(12, 12, 0, 0, 1));
    assert(!villager::can_breed_villagers(12, 11, 0, 0, 1));
    assert(villager::zombie_convert_chance_pct(1) == 0 && villager::zombie_convert_chance_pct(2) == 50 && villager::zombie_convert_chance_pct(3) == 100);

    var r = rng { 33 };
    var zv = villager::ZombieVillagerCure { saved_prof: villager::Profession.Librarian, saved_tier: 3, saved_xp: 80 };
    assert(!villager::start_zombie_villager_cure(zv, 7, false, r));
    assert(villager::start_zombie_villager_cure(zv, 7, true, r));
    assert(zv.cure_ticks_left >= 3600 && zv.cure_ticks_left <= 6000);
    var cured_v = villager::make_villager(100, 0.0, 64.0, 0.0, false);
    var done = false;
    for _ in 6000 {
        if villager::tick_zombie_villager_cure(zv, cured_v, 0, r) { done = true; break; }
    }
    assert(done && cured_v.profession == villager::Profession.Librarian && cured_v.tier == 3);
    assert(villager::reputation_for(cured_v, 7) == 125);
}
