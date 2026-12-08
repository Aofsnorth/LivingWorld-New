// Area 09 deterministic tests: Villagers (13 professions, workstations, 5 tiers,
// 26.3 Abandoned Camp Explorer Maps, 2x/day restock, demand & gossip pricing),
// Raids (Raid Omen, Easy/Normal/Hard wave counts, 5 raider kinds, victory/defeat),
// Piglins (bartering loot table, gold armor neutrality, gold/chest aggro),
// Bosses (Ender Dragon & Wither full lifecycle).

import std;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.world.world;
import lw.world.terrain;
import lw.world.worldgen.end;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.villager;
import lw.entity.raid;
import lw.entity.piglin;
import lw.entity.boss;
import lw.protocol.java;
import lw.server.tick_state;
import lw.server.tick_boss_raid;

fn run_all() {
    test_villager_professions_and_workstations();
    test_villager_5_tiers_trades_and_explorer_maps();
    test_villager_restock_demand_and_gossip();
    test_villager_26_3_trade_sets_rebalance_and_wandering_trader();
    test_raid_omen_waves_composition_victory_and_defeat();
    test_raid_boss_bar_hero_gifts_and_pillager_patrols();
    test_iron_golem_combat_repair_cracks_and_village_spawn();
    test_snow_golem_trail_melt_snowball_and_shear();
    test_piglin_barter_gold_armor_and_aggro();
    test_ender_dragon_crystals_phases_and_rewards();
    test_ender_dragon_dynamic_exit_podium_and_portal_ignition();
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
    // Official Java 26.3 piglin_bartering.json parity: 19 entries, total weight 469 (incl. dried_ghast w=10).
    assert(piglin::BARTER_TOTAL_WEIGHT == 469);
    assert(piglin::BARTER_ENTRY_COUNT == 19);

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
    var seen_dried_ghast = false;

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
        if a.item_name == "dried_ghast" {
            assert(a.count == 1);
            seen_dried_ghast = true;
        }
    }
    assert(seen_pearl && seen_obsidian && seen_crying && seen_fire_res && seen_quartz && seen_gravel && seen_soul_sand && seen_dried_ghast);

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

fn test_villager_26_3_trade_sets_rebalance_and_wandering_trader() {
    // Official Java 26.3 trade_set amounts: Librarian level 5 = 3, all other 64 sets = 2.
    assert(villager::trade_set_amount_26_3(villager::Profession.Librarian, 5) == 3);
    assert(villager::trade_set_amount_26_3(villager::Profession.Librarian, 1) == 2);
    assert(villager::trade_set_amount_26_3(villager::Profession.Armorer, 5) == 2);
    assert(villager::trade_set_amount_26_3(villager::Profession.Cartographer, 2) == 2);

    // Official Java 26.3 trade_rebalance Master Librarian biome-specific enchanted books.
    assert(villager::trade_rebalance_librarian_book(villager::VillagerBiome.Desert) == "minecraft:efficiency");
    assert(villager::trade_rebalance_librarian_book(villager::VillagerBiome.Jungle) == "minecraft:unbreaking");
    assert(villager::trade_rebalance_librarian_book(villager::VillagerBiome.Plains) == "minecraft:protection");
    assert(villager::trade_rebalance_librarian_book(villager::VillagerBiome.Savanna) == "minecraft:sharpness");
    assert(villager::trade_rebalance_librarian_book(villager::VillagerBiome.Snow) == "minecraft:silk_touch");
    assert(villager::trade_rebalance_librarian_book(villager::VillagerBiome.Swamp) == "minecraft:mending");
    assert(villager::trade_rebalance_librarian_book(villager::VillagerBiome.Taiga) == "minecraft:fortune");

    // Wandering Trader 26.3 trade sets: 2 buying + 5 common + 2 uncommon = 9 unique offers.
    var r1 = rng { 2603 };
    var wt = villager::spawn_wandering_trader(501, 10.0, 64.0, 10.0, r1);
    assert(wt.alive && wt.despawn_delay == villager::WANDERING_TRADER_DESPAWN_TICKS);
    assert(villager::WANDERING_TRADER_DESPAWN_TICKS == 48000);
    assert(wt.offers.len == 9);
    assert(wt.buying_count == 2 && wt.common_count == 5 && wt.uncommon_count == 2);

    let emerald_id = villager::resolve_item("emerald");
    // First 2 offers are buying trades (player gives item, receives emerald, max_uses == 2).
    for i in 2 {
        assert(wt.offers[i].sell_item == emerald_id);
        assert(wt.offers[i].buy_a_item != item::ITEM_AIR);
        assert(wt.offers[i].max_uses == 2);
    }
    // Remaining 7 offers (5 common + 2 uncommon) take emerald and sell non-air items.
    for i in 7 {
        let off = wt.offers[2 + i];
        assert(off.buy_a_item == emerald_id);
        assert(off.sell_item != item::ITEM_AIR);
        assert(off.max_uses >= 1);
    }

    // Execute a Wandering Trader buying trade and verify max_uses exhaustion.
    let tr1 = villager::execute_wandering_trade(wt, 0);
    let tr2 = villager::execute_wandering_trade(wt, 0);
    let tr3 = villager::execute_wandering_trade(wt, 0);
    assert(tr1.ok && tr2.ok && !tr3.ok);

    // Despawn after 48000 ticks.
    for _ in villager::WANDERING_TRADER_DESPAWN_TICKS {
        villager::tick_wandering_trader(wt);
    }
    assert(!wt.alive);

    // Wandering Trader spawner: 24000-tick cycle, chance ramps 25 -> 50 -> 75 (cap 75).
    var sp = villager::WanderingTraderSpawner {};
    assert(sp.spawn_chance == 25);
    assert(villager::WANDERING_TRADER_SPAWN_INTERVAL == 24000);
}

fn test_raid_boss_bar_hero_gifts_and_pillager_patrols() {
    // Exact vanilla Java 26.3 wave composition (wave 5: 4 vindicators; wave 7: 5 vindicators).
    let w5 = raid::wave_composition(5, false, raid::DIFFICULTY_HARD);
    let w7 = raid::wave_composition(7, false, raid::DIFFICULTY_HARD);
    assert(w5.vindicators == 4 && w5.pillagers == 4 && w5.ravagers == 1 && w5.evokers == 1);
    assert(w7.vindicators == 5 && w7.pillagers == 2 && w7.witches == 1 && w7.ravagers == 2 && w7.evokers == 2);

    // Raid Boss Bar state across OmenCountdown, Ongoing, and Victory.
    var mgr = raid::RaidManager {};
    let ridx = raid::try_trigger_raid_omen(mgr, 77, 0.0, 64.0, 0.0, 2, 0.0, 64.0, 0.0, 3, raid::DIFFICULTY_EASY);
    assert(ridx >= 0);
    assert(mgr.raids[ridx].total_waves == 4); // Easy 3 + 1 bonus wave for Omen 2
    let bb0 = raid::raid_boss_bar(mgr.raids[ridx]);
    assert(bb0.color == raid::BOSS_BAR_COLOR_RED && bb0.overlay == raid::BOSS_BAR_OVERLAY_NOTCHED_10);
    assert(bb0.progress == 0.0 && bb0.title_key == "event.minecraft.raid");

    for _ in (raid::RAID_OMEN_TICKS / 2) {
        raid::tick_raid(mgr.raids[ridx], 3);
    }
    let bb_half = raid::raid_boss_bar(mgr.raids[ridx]);
    assert(bb_half.progress > 0.49 && bb_half.progress < 0.51);

    for _ in (raid::RAID_OMEN_TICKS / 2) {
        raid::tick_raid(mgr.raids[ridx], 3);
    }
    let bb_wave1 = raid::raid_boss_bar(mgr.raids[ridx]);
    assert(bb_wave1.progress == 1.0 && bb_wave1.raiders_remaining == 3);

    // Hero of the Village discount helper + exact 26.3 gift loot tables.
    assert(raid::hero_discount_amount(20, 1) == 6);  // floor(20 * 0.30) = 6
    assert(raid::hero_discount_amount(20, 5) == 11); // floor(20 * 0.55) = 11
    assert(raid::hero_discount_amount(1, 1) == 1);   // minimum discount 1

    var gr = rng { 4242 };
    let g_baby = raid::roll_hero_gift("unemployed", true, gr);
    assert(g_baby.item_name == "poppy" && g_baby.item_id != item::ITEM_AIR);
    let g_unemp = raid::roll_hero_gift("unemployed", false, gr);
    assert(g_unemp.item_name == "wheat_seeds" && g_unemp.item_id != item::ITEM_AIR);
    let g_lib = raid::roll_hero_gift("librarian", false, gr);
    assert(g_lib.item_name == "book" && g_lib.item_id != item::ITEM_AIR);
    let g_arm = raid::roll_hero_gift("armorer", false, gr);
    assert(g_arm.item_id != item::ITEM_AIR);
    let g_cleric = raid::roll_hero_gift("cleric", false, gr);
    assert((g_cleric.item_name == "redstone" || g_cleric.item_name == "lapis_lazuli") && g_cleric.item_id != item::ITEM_AIR);
    // Fletcher gift table (server-26.3.jar fletcher_gift.json): 26 arrow vs 13 tipped_arrow (2:1 ratio).
    var fl_arrow:  i32 = 0;
    var fl_tipped: i32 = 0;
    for _ in 390 {
        let gf = raid::roll_hero_gift("fletcher", false, gr);
        if gf.item_name == "arrow" { fl_arrow++; } else if gf.item_name == "tipped_arrow" { fl_tipped++; }
    }
    assert(fl_arrow > fl_tipped && fl_arrow > 200 && fl_tipped > 80);

    // Pillager Patrols: 5-day cooldown (120000 ticks), captain with Ominous Banner, Ominous Bottle drop.
    assert(raid::PATROL_INITIAL_DELAY_TICKS == 120000);
    var psp = raid::PatrolSpawner {};
    var pr = rng { 9001 };
    // Blocked before 5 days (120000 ticks).
    let p_early, ok_early = raid::try_spawn_patrol(psp, 100000, raid::DIFFICULTY_NORMAL, 2.0, false, true, 0.0, 64.0, 0.0, pr);
    assert(!ok_early && p_early.members.len == 0);
    // Blocked on Peaceful or near village or when doPatrolSpawning=false.
    let _, ok_peace = raid::try_spawn_patrol(psp, 125000, raid::DIFFICULTY_PEACEFUL, 2.0, false, true, 0.0, 64.0, 0.0, pr);
    let _, ok_vil = raid::try_spawn_patrol(psp, 125000, raid::DIFFICULTY_NORMAL, 2.0, true, true, 0.0, 64.0, 0.0, pr);
    let _, ok_rule = raid::try_spawn_patrol(psp, 125000, raid::DIFFICULTY_NORMAL, 2.0, false, false, 0.0, 64.0, 0.0, pr);
    assert(!ok_peace && !ok_vil && !ok_rule);

    // Valid spawn after 5 days (retry until 20% roll hits).
    var spawned_patrol = false;
    for attempt in 40 {
        let tick_now = 120000 + attempt * 14000;
        psp.next_tick = 0;
        let pat, ok = raid::try_spawn_patrol(psp, tick_now, raid::DIFFICULTY_NORMAL, 2.25, false, true, 100.0, 64.0, 100.0, pr);
        if ok {
            spawned_patrol = true;
            assert(pat.members.len >= 2 && pat.members.len <= 5);
            assert(pat.members[0].is_captain && pat.members[0].has_ominous_banner);
            assert(raid::OMINOUS_BANNER_LAYER_COUNT == 8);
            let drop = raid::on_patrol_captain_killed(pat.members[0], pr);
            assert(drop.drops_ominous_banner && drop.ominous_bottle_level >= 1 && drop.ominous_bottle_level <= 5);
            break;
        }
    }
    assert(spawned_patrol);
}

fn test_iron_golem_combat_repair_cracks_and_village_spawn() {
    var s = mob::Store {};
    let eid = mob::spawn_by_id(s, mob::MOB_IRON_GOLEM, 0.5, -60.0, 0.5);
    assert(eid > 0 && s.mobs.len == 1);
    let idx = 0;
    assert(s.mobs[idx].max_health == 100.0 && s.mobs[idx].health == 100.0);

    // Crackiness stages (Crackiness.GOLEM): >=75% None, 50..74% Low, 25..49% Medium, <25% High.
    assert(mob::iron_golem_crackiness(s.mobs[idx]) == mob::GolemCrackiness.None);
    s.mobs[idx].health = 74.0;
    assert(mob::iron_golem_crackiness(s.mobs[idx]) == mob::GolemCrackiness.Low);
    s.mobs[idx].health = 49.0;
    assert(mob::iron_golem_crackiness(s.mobs[idx]) == mob::GolemCrackiness.Medium);
    s.mobs[idx].health = 24.0;
    assert(mob::iron_golem_crackiness(s.mobs[idx]) == mob::GolemCrackiness.High);

    // Iron ingot repair: +25 HP per ingot, clamped to 100 HP, rejects wrong item or full HP.
    assert(!mob::repair_iron_golem(s.mobs[idx], item::ITEM_GOLD_INGOT));
    assert(mob::repair_iron_golem(s.mobs[idx], item::ITEM_IRON_INGOT));
    assert(s.mobs[idx].health == 49.0);
    assert(mob::iron_golem_crackiness(s.mobs[idx]) == mob::GolemCrackiness.Medium);
    assert(mob::repair_iron_golem(s.mobs[idx], item::ITEM_IRON_INGOT));
    assert(s.mobs[idx].health == 74.0);
    assert(mob::repair_iron_golem(s.mobs[idx], item::ITEM_IRON_INGOT));
    assert(s.mobs[idx].health == 99.0);
    assert(mob::repair_iron_golem(s.mobs[idx], item::ITEM_IRON_INGOT));
    assert(s.mobs[idx].health == 100.0);
    assert(!mob::repair_iron_golem(s.mobs[idx], item::ITEM_IRON_INGOT)); // already full

    // Attack damage roll: Normal = 7.5..21.5, fling vy = 0.4.
    var r = rng { 1337 };
    var min_d: f32 = 999.0;
    var max_d: f32 = 0.0;
    for _ in 200 {
        let d = mob::iron_golem_roll_attack_damage(2, r);
        assert(d >= 7.5 && d <= 21.5);
        if d < min_d { min_d = d; }
        if d > max_d { max_d = d; }
    }
    assert(min_d < 10.0 && max_d > 19.0);
    assert(mob::IRON_GOLEM_FLING_VY == 0.4);

    // Village gossip/panic spawn in 16x13x16 box around villager.
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 555);
    var vs = mob::Store {};
    // Fewer than 3 villagers -> blocked.
    assert(mob::try_spawn_village_iron_golem(vs, w, 0.0, -60.0, 0.0, 2, true, false, r) < 0);
    // Did not sleep recently -> blocked.
    assert(mob::try_spawn_village_iron_golem(vs, w, 0.0, -60.0, 0.0, 3, false, true, r) < 0);
    // 3 villagers who slept + panic -> spawns inside 16x13x16 box.
    let geid = mob::try_spawn_village_iron_golem(vs, w, 0.0, -60.0, 0.0, 3, true, true, r);
    assert(geid > 0 && vs.mobs.len == 1 && vs.mobs[0].species == mob::MOB_IRON_GOLEM);
    // Vanilla offsets are Mth.randomBetweenInclusive(-8, 8) block columns; the entity
    // sits at block center (+0.5), so x/z are in [-7.5, 8.5].
    assert(vs.mobs[0].x >= -7.5 && vs.mobs[0].x <= 8.5);
    assert(vs.mobs[0].y >= -66.0 && vs.mobs[0].y <= -54.0);
    assert(vs.mobs[0].z >= -7.5 && vs.mobs[0].z <= 8.5);
    // Second spawn blocked because an iron golem is already within 16 blocks.
    assert(mob::try_spawn_village_iron_golem(vs, w, 0.0, -60.0, 0.0, 5, true, true, r) < 0);
}

fn test_snow_golem_trail_melt_snowball_and_shear() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 556);
    var sg = mob::make_snow_golem(9001, 2.5, -60.0, 2.5);
    assert(sg.alive && sg.health == 4.0 && sg.max_health == 4.0 && sg.has_pumpkin);

    // Snow trail in cold/temperate biome (temp <= 0.8) with mobGriefing=true places snow layer.
    let placed = mob::tick_snow_golem_trail(sg, w, 0.5, true);
    assert(placed > 0);
    let blk = world::get_block(w, 2, -60, 2);
    assert(blk == blocks::SNOW);

    // No snow trail in hot biome (temp > 0.8) or when mobGriefing=false.
    sg.x = 6.5;
    assert(mob::tick_snow_golem_trail(sg, w, 0.5, false) == 0);
    assert(mob::tick_snow_golem_trail(sg, w, 1.5, true) == 0);

    // Biome melt: 1.0 HP per 20 ticks in hot biome (temp > 1.0) or rain/water.
    for _ in 20 {
        mob::tick_snow_golem_environment(sg, 2.0, false, false);
    }
    assert(sg.health == 3.0 && sg.alive);
    for _ in 20 {
        mob::tick_snow_golem_environment(sg, 0.5, true, false); // rain
    }
    assert(sg.health == 2.0 && sg.alive);
    for _ in 40 {
        mob::tick_snow_golem_environment(sg, 0.5, false, true); // water
    }
    assert(!sg.alive && sg.health == 0.0);

    // Snowball knockback + 3.0 damage vs Blaze, 0.0 vs Zombie.
    var sg2 = mob::make_snow_golem(9002, 0.0, -60.0, 0.0);
    let hit_blaze = mob::snow_golem_snowball_hit(mob::MOB_BLAZE);
    let hit_zombie = mob::snow_golem_snowball_hit(mob::MOB_ZOMBIE);
    assert(hit_blaze.damage == 3.0 && hit_blaze.knockback > 0.0);
    assert(hit_zombie.damage == 0.0 && hit_zombie.knockback > 0.0);

    // Shearing removes pumpkin once and returns carved_pumpkin item ID.
    let drop_id, sheared = mob::shear_snow_golem(sg2);
    assert(sheared && !sg2.has_pumpkin && drop_id != item::ITEM_AIR);
    let _, sheared_again = mob::shear_snow_golem(sg2);
    assert(!sheared_again);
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
    var wb = boss::spawn_wither_edition(0.0, 70.0, 0.0, true);
    assert(wb.max_health == 600.0);
    wb.invuln_ticks = 0;
    wb.health = 290.0;
    assert(boss::is_wither_armored(wb));
    wb.health = 310.0;
    assert(!boss::is_wither_armored(wb));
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

fn count_end_podium_layer(w: world::World&, podium_y: i32, blk_end_portal: u16) -> i32, i32, i32 {
    var lit_portal:     i32 = 0;
    var center_bedrock: i32 = 0;
    var rim_bedrock:    i32 = 0;
    var dz:             i32 = -4;
    while dz <= 4 {
        var dx: i32 = -4;
        while dx <= 4 {
            let r2 = dx * dx + dz * dz;
            if r2 <= 12 {
                let got = world::get_block_dim(w, world::DIM_END, boss::EXIT_PORTAL_X + dx, podium_y, boss::EXIT_PORTAL_Z + dz);
                if dx == 0 && dz == 0 {
                    if got == blocks::BEDROCK { center_bedrock++; }
                } else if r2 <= 6 {
                    if got == blk_end_portal { lit_portal++; }
                } else {
                    if got == blocks::BEDROCK { rim_bedrock++; }
                }
            }
            dx++;
        }
        dz++;
    }
    return lit_portal, center_bedrock, rim_bedrock;
}

fn test_ender_dragon_dynamic_exit_podium_and_portal_ignition() {
    // 1. Default backwards compatibility: exported constants & default EnderDragon exit_portal_y == 64.
    assert(boss::EXIT_PORTAL_X == 0 && boss::EXIT_PORTAL_Y == 64 && boss::EXIT_PORTAL_Z == 0);
    assert(boss::DRAGON_EGG_Y == 68);
    var def_d = boss::EnderDragon {};
    assert(def_d.exit_portal_y == 64 && def_d.dragon_egg_y == 68 && boss::dragon_egg_y(def_d) == 68);
    var d = boss::spawn_ender_dragon(false);
    assert(d.exit_portal_y == 64 && d.dragon_egg_y == 68 && boss::dragon_egg_y(d) == 68);
    assert(d.y == 90.0);

    // 2. Dynamic set_exit_portal_y updates dragon_egg_y, Circling, LandingApproach/Perching, death & respawn.
    boss::set_exit_portal_y(d, 72);
    assert(d.exit_portal_y == 72 && d.dragon_egg_y == 76 && boss::dragon_egg_y(d) == 76);
    var r = rng { 1406 };
    let _ = boss::tick_dragon(d, 0.0, 72.0, 0.0, false, r);
    assert(d.y == 93.0); // 72 + 21

    d.phase = boss::DragonPhase.LandingApproach;
    d.phase_ticks = 0;
    for _ in 40 {
        let _ = boss::tick_dragon(d, 0.0, 72.0, 0.0, false, r);
    }
    assert(d.phase == boss::DragonPhase.Perching && d.x == 0.0 && d.y == 76.0 && d.z == 0.0);

    // Direct exit_portal_y write is also honored by dragon_egg_y() and death sync.
    d.exit_portal_y = 70;
    assert(boss::dragon_egg_y(d) == 74);
    let _ = boss::damage_dragon(d, 500.0, false);
    for _ in boss::DRAGON_DEATH_TICKS {
        let _ = boss::tick_dragon(d, 0.0, 70.0, 0.0, false, r);
    }
    assert(!d.alive && d.exit_portal_open && d.dragon_egg_spawned && d.dragon_egg_y == 74);
    assert(boss::respawn_ender_dragon(d, 4));
    assert(d.exit_portal_y == 70 && d.dragon_egg_y == 74 && d.y == 96.0); // 70 + 26

    // Clamping bounds match EndPodiumFeature vertical headroom [1..222].
    boss::set_exit_portal_y(d, 0);
    assert(d.exit_portal_y == 1 && boss::dragon_egg_y(d) == 5);
    boss::set_exit_portal_y(d, 300);
    assert(d.exit_portal_y == 222 && boss::dragon_egg_y(d) == 226);

    // 3. Vanilla EndPodiumFeature basin count: 21 inner r2 <= 6 cells = 20 end_portal + 1 center bedrock pillar.
    let blk_end_portal = blocks::id_by_name("minecraft:end_portal");
    assert(blk_end_portal != blocks::AIR);
    let ep_i32: i32 = blk_end_portal;
    var active_portal:   i32 = 0;
    var inactive_portal: i32 = 0;
    var inner_cells:     i32 = 0;
    var gdz:             i32 = -4;
    while gdz <= 4 {
        var gdx: i32 = -4;
        while gdx <= 4 {
            let r2 = gdx * gdx + gdz * gdz;
            if r2 <= 6 { inner_cells++; }
            let a_blk = worldgen::end_podium_block_at(gdx, 0, gdz, true, blk_end_portal);
            let i_blk = worldgen::end_podium_block_at(gdx, 0, gdz, false, blk_end_portal);
            if a_blk == ep_i32 { active_portal++; }
            if i_blk == ep_i32 { inactive_portal++; }
            gdx++;
        }
        gdz++;
    }
    assert(inner_cells == 21 && active_portal == 20 && inactive_portal == 0);

    // 4. Multi-seed server integration (including non-64 podium Y): death ignites 20 end_portal blocks +
    //    places DRAGON_EGG at (0, podium_y + 4, 0) on first kill only, records w.block_changes,
    //    and 4-crystal respawn extinguishes basin back to 0 lit blocks.
    let py_42 = terrain::end_exit_podium_y(42);
    let py_12345 = terrain::end_exit_podium_y(12345);
    assert(py_42 >= 64 && py_42 <= 68 && py_12345 >= 64 && py_12345 <= 68);
    assert(py_42 != py_12345);
    assert(py_42 != boss::EXIT_PORTAL_Y || py_12345 != boss::EXIT_PORTAL_Y);

    let seeds: i64[2] = [42, 12345];
    for si in 2 {
        let seed = seeds[si];
        let expected_y = terrain::end_exit_podium_y(seed);
        var rt = server::Runtime {};
        rt.cfg = config::default_config();
        rt.cfg.world.persistence = false;
        rt.cfg.world.spawn_mobs = false;
        var w = world::World {};
        world::init(w, rt.cfg.world, seed);
        var pmgr = player::Manager {};
        var mobs = mob::Store {};
        var jsrv = java_proto::Server {};
        var st = server::BossRaidState {};

        // Immediate sync via start_ender_dragon_for_world.
        server::start_ender_dragon_for_world(st, w, false, world::DIM_END);
        assert(st.dragon.exit_portal_y == expected_y);
        assert(boss::dragon_egg_y(st.dragon) == expected_y + 4);
        let exp_spawn_y: f64 = expected_y + boss::DRAGON_SPAWN_Y_OFFSET;
        assert(st.dragon.y == exp_spawn_y);

        // Also confirm lazy seed sync from start_ender_dragon_dim on first server tick.
        server::start_ender_dragon_dim(st, false, world::DIM_END);
        assert(st.dragon.exit_portal_y == boss::EXIT_PORTAL_Y);
        server::tick_boss_raid_and_spawners(st, rt, w, pmgr, mobs, jsrv, false);
        assert(st.dragon.exit_portal_y == expected_y && st.dragon.dragon_egg_y == expected_y + 4);

        // Initial generated End podium is inactive (0 lit end_portal blocks, 1 center bedrock, 16 rim bedrock).
        let init_lit, init_center, init_rim = count_end_podium_layer(w, expected_y, blk_end_portal);
        assert(init_lit == 0 && init_center == 1 && init_rim == 16);
        assert(world::get_block_dim(w, world::DIM_END, 0, expected_y + 4, 0) == blocks::AIR);

        // First kill: ignite all 20 end_portal basin blocks + spawn DRAGON_EGG at (0, expected_y + 4, 0).
        w.block_changes.clear();
        let _ = boss::damage_dragon(st.dragon, 500.0, false);
        for _ in boss::DRAGON_DEATH_TICKS {
            server::tick_boss_raid_and_spawners(st, rt, w, pmgr, mobs, jsrv, false);
        }
        assert(!st.dragon.alive && st.dragon.exit_portal_open && st.dragon.dragon_egg_spawned && st.exit_portal_ignited);
        assert(st.dragon.xp_dropped == 12000 && st.dragon.dragon_egg_y == expected_y + 4);

        let lit1, center1, rim1 = count_end_podium_layer(w, expected_y, blk_end_portal);
        assert(lit1 == 20 && center1 == 1 && rim1 == 16);
        var py_off: i32 = 0;
        while py_off < 4 {
            assert(world::get_block_dim(w, world::DIM_END, 0, expected_y + py_off, 0) == blocks::BEDROCK);
            py_off++;
        }
        assert(world::get_block_dim(w, world::DIM_END, 0, expected_y + 4, 0) == blocks::DRAGON_EGG);
        assert(world::get_block_dim(w, world::DIM_END, 1, expected_y + 2, 0) != blocks::AIR);
        assert(world::get_block_dim(w, world::DIM_END, -1, expected_y + 2, 0) != blocks::AIR);
        assert(world::get_block_dim(w, world::DIM_END, 0, expected_y + 2, 1) != blocks::AIR);
        assert(world::get_block_dim(w, world::DIM_END, 0, expected_y + 2, -1) != blocks::AIR);

        var portal_change_cnt: i32 = 0;
        var egg_change_cnt:    i32 = 0;
        for bc in w.block_changes {
            if bc.dim == world::DIM_END && bc.y == expected_y && bc.new_state == blk_end_portal {
                portal_change_cnt++;
            }
            if bc.dim == world::DIM_END && bc.x == 0 && bc.y == expected_y + 4 && bc.z == 0 && bc.new_state == blocks::DRAGON_EGG {
                egg_change_cnt++;
            }
        }
        assert(portal_change_cnt == 20 && egg_change_cnt == 1);

        // Respawn requires 4 end crystals: 3 fails with portal still lit.
        assert(!server::try_respawn_ender_dragon(st, w, 3));
        let lit_fail, _, _ = count_end_podium_layer(w, expected_y, blk_end_portal);
        assert(lit_fail == 20);

        // Respawn with 4 crystals extinguishes all 20 end_portal blocks back to AIR.
        w.block_changes.clear();
        assert(server::try_respawn_ender_dragon(st, w, 4));
        assert(st.dragon.alive && !st.dragon.exit_portal_open && !st.exit_portal_ignited);
        assert(st.dragon.exit_portal_y == expected_y && boss::dragon_egg_y(st.dragon) == expected_y + 4);
        let lit_ext, center_ext, rim_ext = count_end_podium_layer(w, expected_y, blk_end_portal);
        assert(lit_ext == 0 && center_ext == 1 && rim_ext == 16);
        var ext_change_cnt: i32 = 0;
        for bc in w.block_changes {
            if bc.dim == world::DIM_END && bc.y == expected_y && bc.old_state == blk_end_portal && bc.new_state == blocks::AIR {
                ext_change_cnt++;
            }
        }
        assert(ext_change_cnt == 20);

        // Second kill re-ignites all 20 end_portal blocks without spawning a second DRAGON_EGG.
        w.block_changes.clear();
        let _ = boss::damage_dragon(st.dragon, 500.0, false);
        for _ in boss::DRAGON_DEATH_TICKS {
            server::tick_boss_raid_and_spawners(st, rt, w, pmgr, mobs, jsrv, false);
        }
        assert(!st.dragon.alive && st.dragon.xp_dropped == 500 && st.dragon.exit_portal_open && !st.dragon.dragon_egg_spawned);
        let lit2, center2, rim2 = count_end_podium_layer(w, expected_y, blk_end_portal);
        assert(lit2 == 20 && center2 == 1 && rim2 == 16);
        assert(world::get_block_dim(w, world::DIM_END, 0, expected_y + 4, 0) == blocks::AIR);

        // Direct boss::respawn_ender_dragon transition also extinguishes on the next server tick.
        assert(boss::respawn_ender_dragon(st.dragon, 4));
        st.has_dragon = true;
        server::tick_boss_raid_and_spawners(st, rt, w, pmgr, mobs, jsrv, false);
        assert(!st.exit_portal_ignited);
        let lit3, _, _ = count_end_podium_layer(w, expected_y, blk_end_portal);
        assert(lit3 == 0);
    }
}
