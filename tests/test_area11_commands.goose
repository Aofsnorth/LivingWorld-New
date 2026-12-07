// Area 11 deterministic unit tests: Vanilla 26.3 commands, target selectors (@p/@a/@r/@s/@e),
// relative coordinates (~), all 17 gamerules, advancements & recipe book, and RBAC op-levels 0..4.

import std;
import math;
import os;
import lw from "../src";
import lw.core.version;
import lw.core.config;
import lw.core.access;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.permission;
import lw.world.world;
import lw.world.weather;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.drops;
import lw.protocol.codec;
import lw.protocol.java_packets;
import lw.command.command;

fn contains_substr(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i <= hay.len - needle.len {
        var ok = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                ok = false;
                break;
            }
        }
        if ok { return true; }
        i++;
    }
    return false;
}

fn test_parser_coords_and_target_selectors() {
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Bedrock, 10.0, 64.0, 0.0, 1);
    let b_idx = player::spawn_player(pmgr, "Bob", version::Edition.Java, 30.0, 64.0, 0.0, 0);
    pmgr.players[s_idx].xp_state.level = 2;
    pmgr.players[a_idx].xp_state.level = 7;
    pmgr.players[b_idx].xp_state.level = 15;

    // Relative / tilde coordinates (float & int) + bounds guard
    let fx1, ok1 = command::parse_coord_f64("~5", 10.0);
    assert(ok1 && abs(fx1 - 15.0) < 0.0001);
    let fx2, ok2 = command::parse_coord_f64("~-2.5", 10.0);
    assert(ok2 && abs(fx2 - 7.5) < 0.0001);
    let fx3, ok3 = command::parse_coord_f64("~", 10.25);
    assert(ok3 && abs(fx3 - 10.25) < 0.0001);
    let ix1, oki1 = command::parse_coord_int("~5", 10.0);
    assert(oki1 && ix1 == 15);
    let _, ok_oob = command::parse_coord_f64("40000000", 0.0);
    assert(!ok_oob);

    // @s, @p, @a, @r, @e
    let ts, oks = command::resolve_targets(pmgr, "Steve", "@s");
    assert(oks && ts.indices.len == 1 && ts.indices[0] == s_idx);

    let tp, okp = command::resolve_targets(pmgr, "Steve", "@p");
    assert(okp && tp.indices.len == 1 && tp.indices[0] == s_idx);

    let ta, oka = command::resolve_targets(pmgr, "Steve", "@a");
    assert(oka && ta.indices.len == 3);

    let tr, okr = command::resolve_targets(pmgr, "Steve", "@r");
    assert(okr && tr.indices.len == 1);

    let te, oke = command::resolve_targets(pmgr, "Steve", "@e[type=player]");
    assert(oke && te.indices.len == 3);

    let te_mob, okm = command::resolve_targets(pmgr, "Steve", "@e[type=zombie]");
    assert(okm && te_mob.indices.len == 0);

    // Bracket filter arguments: gamemode, name negation, distance range, sort, limit, level
    let t_gm, ok_gm = command::resolve_targets(pmgr, "Steve", "@a[gamemode=creative]");
    assert(ok_gm && t_gm.indices.len == 1 && t_gm.indices[0] == a_idx);

    let t_not_steve, ok_ns = command::resolve_targets(pmgr, "Steve", "@a[name=!Steve]");
    assert(ok_ns && t_not_steve.indices.len == 2);

    let t_dist, ok_d = command::resolve_targets(pmgr, "Steve", "@a[distance=5..20]");
    assert(ok_d && t_dist.indices.len == 1 && t_dist.indices[0] == a_idx);

    let t_furthest, ok_f = command::resolve_targets(pmgr, "Steve", "@a[sort=furthest,limit=1]");
    assert(ok_f && t_furthest.indices.len == 1 && t_furthest.indices[0] == b_idx);

    let t_origin, ok_o = command::resolve_targets(pmgr, "Steve", "@p[x=29,y=64,z=0,distance=..5]");
    assert(ok_o && t_origin.indices.len == 1 && t_origin.indices[0] == b_idx);

    let t_lvl, ok_l = command::resolve_targets(pmgr, "Steve", "@a[level=5..10]");
    assert(ok_l && t_lvl.indices.len == 1 && t_lvl.indices[0] == a_idx);

    // Malformed selector rejected
    let _, ok_bad = command::resolve_targets(pmgr, "Steve", "@a[badkey=1]");
    assert(!ok_bad);
}

fn test_gamerules_vanilla_26_3() {
    command::reset_gamerules();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "GM", permission::OP_LEVEL_GAMEMASTER);

    // Verify all 42 vanilla 26.3 gamerules resolve by both legacy camelCase and canonical snake_case
    assert(command::GAMERULE_COUNT == 42);
    for i in command::GAMERULE_COUNT {
        let legacy = command::gamerule_name_at(i);
        let j26 = command::gamerule_java_26_3_name_at(i);
        assert(legacy.len > 0 && j26.len > 0);
        assert(command::find_gamerule_index(legacy) == i);
        assert(command::find_gamerule_index(j26) == i);
        var prefixed: u8[>..] = [];
        prefixed.append("minecraft:");
        prefixed.append(j26);
        assert(command::find_gamerule_index(prefixed) == i);
    }
    assert(command::g_gamerules.immediate_respawn == false);
    assert(command::g_gamerules.freeze_damage == true);
    assert(command::g_gamerules.locator_bar == true);
    assert(command::g_gamerules.max_command_chain_length == 65536);
    assert(command::g_gamerules.command_modification_block_limit == 32768);
    assert(command::g_gamerules.players_nether_portal_default_delay == 80);
    assert(command::g_gamerules.snow_accumulation_height == 1);
    assert(command::g_gamerules.minecart_max_speed == 8);
    assert(command::find_gamerule_index("minecraft:show_advancement_messages") == 17);
    assert(command::find_gamerule_index("minecraft:immediate_respawn") == 18);
    assert(command::find_gamerule_index("minecraft:respawn_radius") == 14);
    assert(command::find_gamerule_index("minecraft:advance_time") == 0);
    assert(command::find_gamerule_index("minecraft:locator_bar") == 36);
    assert(command::find_gamerule_index("minecraft:max_minecart_speed") == 41);
    assert(command::g_gamerules.do_daylight_cycle == true);
    assert(command::g_gamerules.do_weather_cycle == true);
    assert(command::g_gamerules.keep_inventory == false);
    assert(command::g_gamerules.mob_griefing == true);
    assert(command::g_gamerules.do_mob_spawning == true);
    assert(command::g_gamerules.do_fire_tick == true);
    assert(command::g_gamerules.fire_spread_radius_around_player == 128);
    assert(command::gamerule_is_int(5));
    assert(command::g_gamerules.do_tile_drops == true);
    assert(command::g_gamerules.natural_regeneration == true);
    assert(command::g_gamerules.fall_damage == true);
    assert(command::g_gamerules.fire_damage == true);
    assert(command::g_gamerules.drowning_damage == true);
    assert(command::g_gamerules.random_tick_speed == 3);
    assert(command::g_gamerules.pvp == true);
    assert(command::g_gamerules.show_death_messages == true);
    assert(command::g_gamerules.spawn_radius == 10);
    assert(command::g_gamerules.players_sleeping_percentage == 100);
    assert(command::g_gamerules.max_entity_cramming == 24);

    // List all gamerules
    let r_list = command::dispatch("GM", false, "/gamerule", w, pmgr, perms);
    assert(r_list.ok && contains_substr(r_list.output, "doDaylightCycle") && contains_substr(r_list.output, "maxEntityCramming"));

    // Query & set bool gamerules (case-insensitive) + world sync
    let r_q = command::dispatch("GM", false, "/gamerule keepinventory", w, pmgr, perms);
    assert(r_q.ok && r_q.arg_i32 == 0 && contains_substr(r_q.output, "keepInventory") && contains_substr(r_q.output, "false"));

    let r_set_ki = command::dispatch("GM", false, "/gamerule keepInventory true", w, pmgr, perms);
    assert(r_set_ki.ok && command::g_gamerules.keep_inventory == true);

    let r_day = command::dispatch("GM", false, "/gamerule doDaylightCycle false", w, pmgr, perms);
    assert(r_day.ok && !command::g_gamerules.do_daylight_cycle && !w.day_night_cycle);

    let r_wx = command::dispatch("GM", false, "/gamerule doWeatherCycle false", w, pmgr, perms);
    assert(r_wx.ok && !command::g_gamerules.do_weather_cycle && !w.weather_state.cycle_enabled);

    // Set integer gamerules & reject negative/non-integer/wrong-type
    let r_rts = command::dispatch("GM", false, "/gamerule randomTickSpeed 12", w, pmgr, perms);
    assert(r_rts.ok && command::g_gamerules.random_tick_speed == 12 && r_rts.arg_i32 == 12);

    let r_sleep = command::dispatch("GM", false, "/gamerule playersSleepingPercentage 50", w, pmgr, perms);
    assert(r_sleep.ok && command::g_gamerules.players_sleeping_percentage == 50);

    let r_cram = command::dispatch("GM", false, "/gamerule maxEntityCramming 0", w, pmgr, perms);
    assert(r_cram.ok && command::g_gamerules.max_entity_cramming == 0);

    let r_bad_int = command::dispatch("GM", false, "/gamerule randomTickSpeed -5", w, pmgr, perms);
    assert(!r_bad_int.ok);
    let r_bad_bool = command::dispatch("GM", false, "/gamerule pvp maybe", w, pmgr, perms);
    assert(!r_bad_bool.ok);
    let r_unknown = command::dispatch("GM", false, "/gamerule nonexistentRule true", w, pmgr, perms);
    assert(!r_unknown.ok);

    // ICR-W13-P04-02: fire_spread_radius_around_player (index 5) is an integer (default=128, min=-1, 0=off, -1=global)
    let r_fire_q = command::dispatch("GM", false, "/gamerule fire_spread_radius_around_player", w, pmgr, perms);
    assert(r_fire_q.ok && r_fire_q.arg_i32 == 128 && contains_substr(r_fire_q.output, "128"));
    let r_fire_0 = command::dispatch("GM", false, "/gamerule fire_spread_radius_around_player 0", w, pmgr, perms);
    assert(r_fire_0.ok && r_fire_0.arg_i32 == 0 && command::g_gamerules.fire_spread_radius_around_player == 0 && !command::g_gamerules.do_fire_tick);
    let r_fire_neg1 = command::dispatch("GM", false, "/gamerule minecraft:fire_spread_radius_around_player -1", w, pmgr, perms);
    assert(r_fire_neg1.ok && r_fire_neg1.arg_i32 == -1 && command::g_gamerules.fire_spread_radius_around_player == -1 && command::g_gamerules.do_fire_tick);
    let r_fire_64 = command::dispatch("GM", false, "/gamerule fire_spread_radius_around_player 64", w, pmgr, perms);
    assert(r_fire_64.ok && r_fire_64.arg_i32 == 64 && command::g_gamerules.fire_spread_radius_around_player == 64);
    assert(!command::dispatch("GM", false, "/gamerule fire_spread_radius_around_player -2", w, pmgr, perms).ok);
    assert(!command::dispatch("GM", false, "/gamerule fire_spread_radius_around_player true", w, pmgr, perms).ok);
    // Legacy/Bedrock doFireTick bool alias maps false->0 and true->128
    let r_df_off = command::dispatch("GM", false, "/gamerule doFireTick false", w, pmgr, perms);
    assert(r_df_off.ok && command::g_gamerules.fire_spread_radius_around_player == 0 && !command::g_gamerules.do_fire_tick);
    let r_df_on = command::dispatch("GM", false, "/gamerule doFireTick true", w, pmgr, perms);
    assert(r_df_on.ok && command::g_gamerules.fire_spread_radius_around_player == 128 && command::g_gamerules.do_fire_tick);
}

fn test_advancements_and_recipe_book() {
    command::reset_advancements();
    command::reset_recipe_book();

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 99);
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "Alex", version::Edition.Bedrock, 5.0, 64.0, 0.0, 0);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);

    // Core triggers: inventory, dimension, entity_killed
    assert(command::trigger_inventory_changed(command::g_advancements, "Steve", "cobblestone") == 2);
    assert(command::adv_has(command::g_advancements, "Steve", "minecraft:story/root"));
    assert(command::adv_has(command::g_advancements, "Steve", "story/mine_stone"));
    assert(command::trigger_dimension_changed(command::g_advancements, "Steve", world::DIM_NETHER) == 2);
    assert(command::adv_has(command::g_advancements, "Steve", "minecraft:nether/root"));
    assert(command::trigger_dimension_changed(command::g_advancements, "Steve", world::DIM_END) == 2);
    assert(command::adv_has(command::g_advancements, "Steve", "minecraft:end/root"));
    assert(command::trigger_entity_killed(command::g_advancements, "Steve", "minecraft:ender_dragon") == 1);
    assert(command::adv_has(command::g_advancements, "Steve", "minecraft:end/kill_dragon"));

    // /advancement grant|revoke with only, until, from, through, everything
    let a1 = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:story/mine_diamond", w, pmgr, perms);
    assert(a1.ok && a1.arg_i32 == 1 && command::adv_has(command::g_advancements, "Alex", "story/mine_diamond"));

    let a2 = command::dispatch("Steve", false, "/advancement grant Alex until story/smelt_iron", w, pmgr, perms);
    assert(a2.ok && a2.arg_i32 == 4);
    assert(command::adv_has(command::g_advancements, "Alex", "story/root"));
    assert(command::adv_has(command::g_advancements, "Alex", "story/upgrade_tools"));
    assert(command::adv_has(command::g_advancements, "Alex", "story/smelt_iron"));

    let a3 = command::dispatch("Steve", false, "/advancement grant Alex from end/kill_dragon", w, pmgr, perms);
    assert(a3.ok && a3.arg_i32 == 8);
    assert(command::adv_has(command::g_advancements, "Alex", "end/elytra"));
    assert(command::adv_has(command::g_advancements, "Alex", "end/levitate"));
    assert(command::adv_has(command::g_advancements, "Alex", "end/respawn_dragon"));
    assert(command::adv_has(command::g_advancements, "Alex", "end/dragon_breath"));

    // Verify through (ancestors + descendants) and everything (all 126)
    let a_rev0 = command::dispatch("Steve", false, "/advancement revoke Alex everything", w, pmgr, perms);
    assert(a_rev0.ok && command::adv_completed_count(command::g_advancements, "Alex") == 0);
    let a_thr = command::dispatch("Steve", false, "/advancement grant Alex through end/find_end_city", w, pmgr, perms);
    assert(a_thr.ok && a_thr.arg_i32 == 6);
    assert(command::adv_has(command::g_advancements, "Alex", "end/root"));
    assert(command::adv_has(command::g_advancements, "Alex", "end/kill_dragon"));
    assert(command::adv_has(command::g_advancements, "Alex", "end/enter_end_gateway"));
    assert(command::adv_has(command::g_advancements, "Alex", "end/find_end_city"));
    assert(command::adv_has(command::g_advancements, "Alex", "end/elytra"));
    assert(command::adv_has(command::g_advancements, "Alex", "end/levitate"));

    // Verify story/smelt_iron descendants (13 in official Java 26.3 server-26.3.jar)
    let _ = command::dispatch("Steve", false, "/advancement revoke Alex everything", w, pmgr, perms);
    let a_smelt_from = command::dispatch("Steve", false, "/advancement grant Alex from story/smelt_iron", w, pmgr, perms);
    assert(a_smelt_from.ok && a_smelt_from.arg_i32 == 13);

    let a_all = command::dispatch("Steve", false, "/advancement grant Alex everything", w, pmgr, perms);
    assert(a_all.ok && command::adv_completed_count(command::g_advancements, "Alex") == command::ADV_COUNT as i32);
    assert(command::adv_has(command::g_advancements, "Alex", "husbandry/tame_an_animal"));

    let a4 = command::dispatch("Steve", false, "/advancement revoke Alex everything", w, pmgr, perms);
    assert(a4.ok && command::adv_completed_count(command::g_advancements, "Alex") == 0);

    // Verify all 126 vanilla 26.3 advancements resolve cleanly across lo (0..63) and hi (64..125) words
    assert(command::ADV_COUNT == 126);
    for i in command::ADV_COUNT {
        let sp = command::advancement_spec_at(i);
        assert(sp.id.len > 0 && sp.title.len > 0 && sp.parent_id < command::ADV_COUNT);
        assert(command::find_advancement_index(sp.id) == i);
    }

    // Explicit hi-word (index >= 64) advancement grant/revoke, DAG traversal, pending toast, and triggers
    assert(command::find_advancement_index("minecraft:adventure/shoot_arrow") == 67);
    assert(command::find_advancement_index("minecraft:adventure/totem_of_undying") == 69);
    assert(command::find_advancement_index("minecraft:adventure/brush_armadillo") == 91);
    assert(command::find_advancement_index("minecraft:adventure/heart_transplanter") == 92);
    assert(command::find_advancement_index("minecraft:adventure/spear_many_mobs") == 93);
    assert(command::find_advancement_index("minecraft:adventure/use_lodestone") == 94);
    assert(command::find_advancement_index("minecraft:husbandry/root") == 95);
    assert(command::find_advancement_index("minecraft:husbandry/place_dried_ghast_in_water") == 124);
    assert(command::find_advancement_index("minecraft:husbandry/uh_oh") == 125);
    assert(command::find_advancement_index("minecraft:husbandry/brush_armadillo") == -1);
    assert(command::find_advancement_index("minecraft:nether/use_lodestone") == -1);
    let _ = command::dispatch("Steve", false, "/advancement revoke Alex everything", w, pmgr, perms);
    let _, _ = command::adv_take_pending(command::g_advancements, "Alex");
    let a_hi_only = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:husbandry/uh_oh", w, pmgr, perms);
    assert(a_hi_only.ok && a_hi_only.arg_i32 == 1);
    assert(command::adv_has(command::g_advancements, "Alex", "minecraft:husbandry/uh_oh"));
    assert(command::adv_completed_count(command::g_advancements, "Alex") == 1);
    let hi_lo, hi_hi = command::adv_get_masks(command::g_advancements, "Alex");
    assert(hi_lo == 0 && hi_hi != 0);
    let pend_lo, pend_hi = command::adv_take_pending(command::g_advancements, "Alex");
    assert(pend_lo == 0 && pend_hi != 0);
    let a_hi_rev = command::dispatch("Steve", false, "/advancement revoke Alex only minecraft:husbandry/uh_oh", w, pmgr, perms);
    assert(a_hi_rev.ok && a_hi_rev.arg_i32 == 1 && command::adv_completed_count(command::g_advancements, "Alex") == 0);
    assert(command::trigger_totem_used(command::g_advancements, "Alex") == 2);
    assert(command::adv_has(command::g_advancements, "Alex", "adventure/totem_of_undying"));
    assert(command::trigger_tame_animal(command::g_advancements, "Alex") == 2);
    assert(command::adv_has(command::g_advancements, "Alex", "husbandry/tame_an_animal"));
    assert(command::trigger_inventory_changed(command::g_advancements, "Alex", "armadillo_scute") == 1);
    assert(command::adv_has(command::g_advancements, "Alex", "adventure/brush_armadillo"));
    let _ = command::dispatch("Steve", false, "/advancement revoke Alex everything", w, pmgr, perms);

    let a5 = command::dispatch("Steve", false, "/advancement grant @a only story/root", w, pmgr, perms);
    assert(a5.ok && command::adv_has(command::g_advancements, "Alex", "story/root"));

    let a_bad = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:fake/adv", w, pmgr, perms);
    assert(!a_bad.ok);

    // W13-P09: Bitmask clamping, pending revoke tracking, per-criterion progress, triggers, and vanilla feedback.
    command::reset_advancements();
    let clamped = command::adv_apply_masks(command::g_advancements, "ClampUser", ~(0 as u64), ~(0 as u64), true);
    assert(clamped == command::ADV_COUNT as i32);
    assert(command::adv_completed_count(command::g_advancements, "ClampUser") == command::ADV_COUNT as i32);
    let _, _ = command::adv_take_pending(command::g_advancements, "ClampUser");
    let rev_lo, rev_hi, ok_only = command::adv_mode_masks("only", 40);
    assert(ok_only && command::adv_mode_count("only", 40) == 1);
    assert(command::adv_apply_masks(command::g_advancements, "ClampUser", rev_lo, rev_hi, false) == 1);
    assert(command::has_pending_revokes(command::g_advancements));
    let pr_lo, pr_hi = command::adv_take_pending_revokes(command::g_advancements, "ClampUser");
    assert(command::adv_has_bit(pr_lo, pr_hi, 40) && !command::has_pending_revokes(command::g_advancements));

    // Criterion tracking: any_of (story/obtain_armor = 4) and all_of (nether/netherite_armor = 27)
    assert(command::adv_is_valid_criterion(4, "iron_helmet"));
    assert(!command::adv_is_valid_criterion(4, "bogus_criterion"));
    assert(command::adv_grant_criterion(command::g_advancements, "CritUser", 4, "iron_helmet"));
    assert(!command::adv_grant_criterion(command::g_advancements, "CritUser", 4, "iron_helmet"));
    assert(command::adv_has(command::g_advancements, "CritUser", "story/obtain_armor"));
    assert(command::adv_grant_criterion(command::g_advancements, "CritUser", 4, "iron_boots"));
    assert(command::adv_revoke_criterion(command::g_advancements, "CritUser", 4, "iron_helmet"));
    assert(command::adv_has(command::g_advancements, "CritUser", "story/obtain_armor"));
    assert(command::adv_revoke_criterion(command::g_advancements, "CritUser", 4, "iron_boots"));
    assert(!command::adv_has(command::g_advancements, "CritUser", "story/obtain_armor"));

    // All-of netherite armor via trigger_inventory_changed (requires all 4 pieces)
    assert(command::trigger_inventory_changed(command::g_advancements, "CritUser", "netherite_helmet") == 0);
    assert(command::trigger_inventory_changed(command::g_advancements, "CritUser", "netherite_chestplate") == 0);
    assert(command::trigger_inventory_changed(command::g_advancements, "CritUser", "netherite_leggings") == 0);
    assert(!command::adv_has(command::g_advancements, "CritUser", "nether/netherite_armor"));
    assert(command::adv_granted_criteria_count(command::g_advancements, "CritUser", 27) == 3);
    assert(command::trigger_inventory_changed(command::g_advancements, "CritUser", "netherite_boots") == 1);
    assert(command::adv_has(command::g_advancements, "CritUser", "nether/netherite_armor"));
    // Revoking 1 criterion from a whole-advancement grant materializes the remaining criteria and un-completes it
    let nlo, nhi = command::adv_bit_at(27);
    let _ = command::adv_apply_masks(command::g_advancements, "WholeUser", nlo, nhi, true);
    assert(command::adv_has_criterion(command::g_advancements, "WholeUser", 27, "netherite_helmet"));
    assert(command::adv_revoke_criterion(command::g_advancements, "WholeUser", 27, "netherite_helmet"));
    assert(!command::adv_has(command::g_advancements, "WholeUser", "nether/netherite_armor"));
    assert(command::adv_granted_criteria_count(command::g_advancements, "WholeUser", 27) == 3);

    // 26.3 Wilderness Bound / hostile mob trigger additions
    assert(command::trigger_inventory_changed(command::g_advancements, "WbUser", "poplar_log") == 1);
    assert(command::adv_has(command::g_advancements, "WbUser", "story/root"));
    assert(command::trigger_entity_killed(command::g_advancements, "WbUser", "minecraft:creaking") == 2);
    assert(command::adv_has(command::g_advancements, "WbUser", "adventure/kill_a_mob"));

    // Vanilla Java 26.3 /advancement feedback formatting
    var fb: u8[>..] = [];
    assert(command::adv_format_feedback(fb, true, "only", 9, "", 1, 1, "Steve"));
    assert(fb == "Granted the advancement [Diamonds!] to Steve");
    assert(!command::adv_format_feedback(fb, true, "only", 9, "", 0, 1, "Steve"));
    assert(fb == "Couldn't grant advancement [Diamonds!] to Steve as they already have it");
    assert(command::adv_format_feedback(fb, false, "only", 4, "iron_helmet", 1, 1, "Alex"));
    assert(fb == "Revoked criterion 'iron_helmet' of advancement [Suit Up] from Alex");
    assert(!command::adv_format_feedback(fb, false, "only", 4, "iron_helmet", 0, 2, "Alex"));
    assert(fb == "Couldn't revoke criterion 'iron_helmet' of advancement [Suit Up] from 2 players as they don't have it");
    assert(command::adv_format_feedback(fb, true, "everything", -1, "", 126, 1, "Steve"));
    assert(fb == "Granted 126 advancements to Steve");
    assert(!command::adv_format_feedback(fb, false, "everything", -1, "", 0, 2, "Steve"));
    assert(fb == "Couldn't revoke 126 advancements from 2 players as they don't have them");

    // ICR-W13-P09-01: /advancement command wiring for optional <criterion> & vanilla feedback/error status
    command::reset_advancements();
    let ac1 = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:story/obtain_armor iron_helmet", w, pmgr, perms);
    assert(ac1.ok && ac1.arg_i32 == 1 && ac1.output == "Granted criterion 'iron_helmet' of advancement [Suit Up] to Alex");
    assert(command::adv_has(command::g_advancements, "Alex", "story/obtain_armor"));
    let ac2 = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:story/obtain_armor iron_helmet", w, pmgr, perms);
    assert(!ac2.ok && ac2.output == "Couldn't grant criterion 'iron_helmet' of advancement [Suit Up] to Alex as they already have it");
    let ac3 = command::dispatch("Steve", false, "/advancement revoke Alex only minecraft:story/obtain_armor iron_helmet", w, pmgr, perms);
    assert(ac3.ok && ac3.arg_i32 == 1 && ac3.output == "Revoked criterion 'iron_helmet' of advancement [Suit Up] from Alex");
    assert(!command::adv_has(command::g_advancements, "Alex", "story/obtain_armor"));
    let ac_bad = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:story/obtain_armor bogus_crit", w, pmgr, perms);
    assert(!ac_bad.ok);
    let ac_whole1 = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:story/mine_diamond", w, pmgr, perms);
    assert(ac_whole1.ok && ac_whole1.output == "Granted the advancement [Diamonds!] to Alex");
    let ac_whole2 = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:story/mine_diamond", w, pmgr, perms);
    assert(!ac_whole2.ok && ac_whole2.output == "Couldn't grant advancement [Diamonds!] to Alex as they already have it");

    // Statistics tracking (PL7)
    command::reset_stats();
    command::stat_add(command::g_stats, "Steve", "minecraft:mined", "minecraft:stone", 12);
    command::stat_add(command::g_stats, "Steve", "mined", "stone", 5);
    assert(command::stat_get(command::g_stats, "Steve", "minecraft:mined", "minecraft:stone") == 17);
    command::stat_set(command::g_stats, "Steve", "minecraft:custom", "minecraft:play_time", 2400);
    assert(command::stat_get(command::g_stats, "Steve", "custom", "play_time") == 2400);
    assert(command::stat_get(command::g_stats, "Alex", "mined", "stone") == 0);

    // Verify all 2,042 official Java 26.3 recipes (original 43 at 0..42 + 1,999 sorted tail)
    assert(command::RECIPE_BOOK_COUNT == 2042);
    for i in command::RECIPE_BOOK_COUNT {
        let rid = command::recipe_id_at(i);
        assert(rid.len > 0 && command::find_recipe_index(rid) == i);
    }

    // /recipe give|take (single + wildcard across @a, including official Java 26.3 recipes beyond original 43)
    let r1 = command::dispatch("Steve", false, "/recipe give Alex minecraft:straw_bed", w, pmgr, perms);
    assert(r1.ok && r1.arg_i32 == 1 && command::recipe_has(command::g_recipe_book, "Alex", "straw_bed"));
    let r1_cu = command::dispatch("Steve", false, "/recipe give Alex minecraft:copper_pickaxe", w, pmgr, perms);
    assert(r1_cu.ok && r1_cu.arg_i32 == 1 && command::recipe_has(command::g_recipe_book, "Alex", "copper_pickaxe"));

    // Official Java 26.3 recipes beyond original 43: top-level, stonecutting, brewing subdir, case-insensitive, prefix-optional
    let r_self_1 = command::dispatch("Steve", false, "/recipe give @s minecraft:acacia_boat", w, pmgr, perms);
    assert(r_self_1.ok && r_self_1.arg_i32 == 1 && command::recipe_has(command::g_recipe_book, "Steve", "acacia_boat"));
    let r_self_1_dup = command::dispatch("Steve", false, "/recipe give @s acacia_boat", w, pmgr, perms);
    assert(r_self_1_dup.ok && r_self_1_dup.arg_i32 == 0);
    let r_self_2 = command::dispatch(
        "Steve",
        false,
        "/recipe give @s MINECRAFT:Waxed_Weathered_Cut_Copper_Stairs_From_Waxed_Weathered_Cut_Copper_Stonecutting",
        w,
        pmgr,
        perms,
    );
    assert(
        r_self_2.ok
            && r_self_2.arg_i32 == 1
            && command::recipe_has(
                command::g_recipe_book,
                "Steve",
                "waxed_weathered_cut_copper_stairs_from_waxed_weathered_cut_copper_stonecutting",
            ),
    );
    let r_self_3 = command::dispatch(
        "Steve",
        false,
        "/recipe give @s minecraft:brewing/potion_awkward_blaze_powder",
        w,
        pmgr,
        perms,
    );
    assert(
        r_self_3.ok
            && r_self_3.arg_i32 == 1
            && command::recipe_has(command::g_recipe_book, "Steve", "brewing/potion_awkward_blaze_powder"),
    );
    let r_self_4 = command::dispatch("Steve", false, "/recipe give @s yellow_wool_stairs", w, pmgr, perms);
    assert(
        r_self_4.ok
            && r_self_4.arg_i32 == 1
            && command::recipe_has(command::g_recipe_book, "Steve", "minecraft:yellow_wool_stairs"),
    );
    assert(command::recipe_unlocked_count(command::g_recipe_book, "Steve") == 4);

    let r_take_self = command::dispatch("Steve", false, "/recipe take @s brewing/potion_awkward_blaze_powder", w, pmgr, perms);
    assert(
        r_take_self.ok
            && r_take_self.arg_i32 == 1
            && !command::recipe_has(command::g_recipe_book, "Steve", "minecraft:brewing/potion_awkward_blaze_powder"),
    );
    assert(command::recipe_unlocked_count(command::g_recipe_book, "Steve") == 3);

    let r2 = command::dispatch("Steve", false, "/recipe give @a *", w, pmgr, perms);
    assert(r2.ok && command::recipe_unlocked_count(command::g_recipe_book, "Steve") == command::RECIPE_BOOK_COUNT as i32);
    assert(command::recipe_unlocked_count(command::g_recipe_book, "Alex") == command::RECIPE_BOOK_COUNT as i32);

    let r3 = command::dispatch("Steve", false, "/recipe take Alex decorated_pot", w, pmgr, perms);
    assert(r3.ok && r3.arg_i32 == 1 && !command::recipe_has(command::g_recipe_book, "Alex", "minecraft:decorated_pot"));

    let r4 = command::dispatch("Steve", false, "/recipe take Alex *", w, pmgr, perms);
    assert(r4.ok && command::recipe_unlocked_count(command::g_recipe_book, "Alex") == 0);

    let r_bad = command::dispatch("Steve", false, "/recipe give Alex minecraft:nonexistent_recipe", w, pmgr, perms);
    assert(!r_bad.ok);
    let r_bad_ns = command::dispatch("Steve", false, "/recipe give @s custom:oak_planks", w, pmgr, perms);
    assert(!r_bad_ns.ok);
}

fn test_rbac_op_levels_0_to_4() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 777);
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "P0", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "P1", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "P2", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "P3", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "P4", version::Edition.Java, 0.0, 64.0, 0.0, 0);

    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "P0", 0);
    permission::set_op_level(perms, "P1", 1);
    permission::set_op_level(perms, "P2", 2);
    permission::set_op_level(perms, "P3", 3);
    permission::set_op_level(perms, "P4", 4);

    assert(permission::op_level_of(perms, "P0") == 0 && !permission::is_op(perms, "P0"));
    assert(permission::op_level_of(perms, "P1") == 1 && permission::is_op(perms, "P1"));
    assert(permission::op_level_of(perms, "P2") == 2);
    assert(permission::op_level_of(perms, "P3") == 3);
    assert(permission::op_level_of(perms, "P4") == 4);

    // Level 0: allowed /list & /say; denied /gamemode, /op, /stop
    assert(command::dispatch("P0", false, "/list", w, pmgr, perms).ok);
    assert(command::dispatch("P0", false, "/say hello", w, pmgr, perms).ok);
    assert(!command::dispatch("P0", false, "/gamemode creative", w, pmgr, perms).ok);
    assert(!command::dispatch("P0", false, "/op P0", w, pmgr, perms).ok);
    assert(!command::dispatch("P0", false, "/stop", w, pmgr, perms).ok);

    // Level 1: still denied level-2 commands
    assert(!command::dispatch("P1", false, "/gamemode creative", w, pmgr, perms).ok);
    assert(!command::dispatch("P1", false, "/gamerule pvp false", w, pmgr, perms).ok);

    // Level 2: allowed world/player commands; denied level-3 (/op, /ban, /whitelist) & level-4 (/stop)
    assert(command::dispatch("P2", false, "/gamemode creative", w, pmgr, perms).ok);
    assert(command::dispatch("P2", false, "/seed", w, pmgr, perms).ok);
    assert(!command::dispatch("P2", false, "/op P0", w, pmgr, perms).ok);
    assert(!command::dispatch("P2", false, "/ban P0 griefing", w, pmgr, perms).ok);
    assert(!command::dispatch("P2", false, "/whitelist on", w, pmgr, perms).ok);
    assert(!command::dispatch("P2", false, "/stop", w, pmgr, perms).ok);

    // Level 3: allowed /op, /ban, /pardon, /whitelist, /kick; denied level-4 (/stop)
    assert(command::dispatch("P3", false, "/op P0 2", w, pmgr, perms).ok);
    assert(permission::op_level_of(perms, "P0") == 2);
    assert(command::dispatch("P3", false, "/deop P0", w, pmgr, perms).ok);
    assert(permission::op_level_of(perms, "P0") == 0);
    assert(!command::dispatch("P3", false, "/stop", w, pmgr, perms).ok);

    // Level 4: allowed /stop
    let r_stop = command::dispatch("P4", false, "/stop", w, pmgr, perms);
    assert(r_stop.ok && r_stop.request_stop);

    // /perm oplevel & /perm unset + JSON round-trip preserving op_level
    assert(command::dispatch("P3", false, "/perm grant P0 livingworld.command.seed", w, pmgr, perms).ok);
    assert(command::dispatch("P0", false, "/seed", w, pmgr, perms).ok);
    assert(command::dispatch("P3", false, "/perm unset P0 livingworld.command.seed", w, pmgr, perms).ok);
    assert(!command::dispatch("P0", false, "/seed", w, pmgr, perms).ok);

    let tmp_path = "tmp_area11_perms_oplevel.json";
    let _ = delete_file(tmp_path);
    assert(permission::save_file(perms, tmp_path));
    var reloaded = permission::Engine {};
    assert(permission::load_file(reloaded, tmp_path));
    assert(permission::op_level_of(reloaded, "P2") == 2);
    assert(permission::op_level_of(reloaded, "P3") == 3);
    assert(permission::op_level_of(reloaded, "P4") == 4);
    let _ = delete_file(tmp_path);
}

fn test_core_vanilla_commands_dispatch() {
    command::reset_bans();
    command::reset_gamerules();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26300);
    w.age = 48500;
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 10.0, 64.0, 20.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Bedrock, 20.0, 64.0, 20.0, 0);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op(perms, "Steve", true);

    // /seed & /difficulty
    let r_seed = command::dispatch("Steve", false, "/seed", w, pmgr, perms);
    assert(r_seed.ok && r_seed.arg_i64 == 26300 && contains_substr(r_seed.output, "26300"));
    let r_diff_q = command::dispatch("Steve", false, "/difficulty", w, pmgr, perms);
    assert(r_diff_q.ok && r_diff_q.arg_i32 == 2 && contains_substr(r_diff_q.output, "normal"));
    let r_diff_set = command::dispatch("Steve", false, "/difficulty hard", w, pmgr, perms);
    assert(r_diff_set.ok && w.difficulty == 3 && contains_substr(r_diff_set.output, "hard"));

    // /time query gametime & day, /weather with custom duration
    let r_gt = command::dispatch("Steve", false, "/time query gametime", w, pmgr, perms);
    assert(r_gt.ok && r_gt.arg_i64 == 48500);
    let r_day = command::dispatch("Steve", false, "/time query day", w, pmgr, perms);
    assert(r_day.ok && r_day.arg_i64 == 2);
    let r_wx = command::dispatch("Steve", false, "/weather rain 120", w, pmgr, perms);
    assert(r_wx.ok && w.weather_state.ticks_left == 2400);

    // /setblock keep mode + /fill hollow & outline
    assert(command::dispatch("Steve", false, "/setblock 5 70 5 stone replace", w, pmgr, perms).ok);
    assert(world::get_block(w, 5, 70, 5) == blocks::STONE);
    assert(!command::dispatch("Steve", false, "/setblock 5 70 5 obsidian keep", w, pmgr, perms).ok);
    assert(world::get_block(w, 5, 70, 5) == blocks::STONE);

    assert(command::dispatch("Steve", false, "/fill 0 70 0 2 72 2 stone hollow", w, pmgr, perms).ok);
    assert(world::get_block(w, 0, 70, 0) == blocks::STONE);
    assert(world::get_block(w, 1, 71, 1) == blocks::AIR);

    // Multi-target /gamemode @a, /give @a, /tp @a, /effect give & clear
    assert(command::dispatch("Steve", false, "/gamemode adventure @a", w, pmgr, perms).ok);
    assert(pmgr.players[s_idx].gamemode == 2 && pmgr.players[a_idx].gamemode == 2);

    assert(command::dispatch("Steve", false, "/give @a diamond 4", w, pmgr, perms).ok);
    assert(pmgr.players[s_idx].inventory[0].item_id == item::ITEM_DIAMOND && pmgr.players[s_idx].inventory[0].count == 4);
    assert(pmgr.players[a_idx].inventory[0].item_id == item::ITEM_DIAMOND && pmgr.players[a_idx].inventory[0].count == 4);

    assert(command::dispatch("Steve", false, "/tp @a 50 80 -10", w, pmgr, perms).ok);
    assert(abs(pmgr.players[s_idx].x - 50.0) < 0.001 && abs(pmgr.players[a_idx].x - 50.0) < 0.001);

    // Vanilla /effect give <targets> <effect> [sec] [amp] + /effect clear
    let ef1 = command::dispatch("Steve", false, "/effect give @a speed infinite 2", w, pmgr, perms);
    assert(ef1.ok && player::has_effect(pmgr.players[s_idx], player::EFFECT_SPEED));
    assert(player::has_effect(pmgr.players[a_idx], player::EFFECT_SPEED));
    let ef2 = command::dispatch("Steve", false, "/effect clear @a", w, pmgr, perms);
    assert(ef2.ok && !player::has_effect(pmgr.players[s_idx], player::EFFECT_SPEED));
    assert(!player::has_effect(pmgr.players[a_idx], player::EFFECT_SPEED));

    // /kill with selector
    let k1 = command::dispatch("Steve", false, "/kill @a[name=Alex]", w, pmgr, perms);
    assert(k1.ok && k1.arg_i32 == 1 && !pmgr.players[a_idx].alive && pmgr.players[s_idx].alive);

    // /ban & /pardon
    let b1 = command::dispatch("Steve", false, "/ban Alex \"rule violation\"", w, pmgr, perms);
    assert(b1.ok && command::is_banned("Alex") && b1.extra_text == "rule violation");
    let p1 = command::dispatch("Steve", false, "/pardon Alex", w, pmgr, perms);
    assert(p1.ok && !command::is_banned("Alex"));
    assert(!command::dispatch("Steve", false, "/pardon Alex", w, pmgr, perms).ok);

    // Registry backward compatibility + full 97-command registry (94/94 Vanilla Java 26.3 + 3 LivingWorld specs) & CB_PLAY_COMMANDS wire tree integrity
    assert(command::spec_count() == 23);
    assert(command::total_spec_count() == 97);
    assert(command::all_spec_count() == 97);
    for i in command::total_spec_count() {
        let sp = command::spec_at(i);
        assert(sp.name.len > 0 && sp.usage.len > 0 && sp.description.len > 0 && sp.op_level <= 4);
        let found, ok_sp = command::find_spec(sp.name);
        assert(ok_sp && found.name == command::canonical_command(sp.name));
    }
    // Verify newly wired commands (/place, /fillbiome, /locate, /loot, PL10 admin) are advertised in CB_PLAY_COMMANDS
    var cmd_pkt: u8[>..] = [];
    java_packets::encode_commands_for_level(cmd_pkt, 4);
    assert(cmd_pkt.len > 100);
    assert(contains_substr(cmd_pkt, "place"));
    assert(contains_substr(cmd_pkt, "fillbiome"));
    assert(contains_substr(cmd_pkt, "locate"));
    assert(contains_substr(cmd_pkt, "loot"));
    assert(contains_substr(cmd_pkt, "ban-ip"));
    assert(contains_substr(cmd_pkt, "save-all"));
    assert(contains_substr(cmd_pkt, "reload"));
    assert(contains_substr(cmd_pkt, "perf"));
    // Regression: Java 26.3 server-only worldgen registries must use minecraft:resource_key (47),
    // never minecraft:resource (46), or retail clients throw IllegalStateException on join.
    var bad_feat: u8[>..] = [];
    bad_feat.push(java_packets::JCMD_PARSER_RESOURCE as u8);
    bad_feat.push(37);
    for ch in "minecraft:worldgen/configured_feature" { bad_feat.push(ch); }
    assert(!contains_substr(cmd_pkt, bad_feat));
    var ok_feat: u8[>..] = [];
    ok_feat.push(java_packets::JCMD_PARSER_RESOURCE_KEY as u8);
    ok_feat.push(37);
    for ch in "minecraft:worldgen/configured_feature" { ok_feat.push(ch); }
    assert(contains_substr(cmd_pkt, ok_feat));
}

fn test_summon_zombie_id_and_centering() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "Steve", version::Edition.Java, 10.0, 64.0, 20.0, 1);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);

    // /summon zombie 5 64 5 -> target_name="zombie", centered (5.5, 64.0, 5.5), Java 26.3 type ID 154
    let r_z = command::dispatch("Steve", false, "/summon zombie 5 64 5", w, pmgr, perms);
    let is_sum_z = match r_z.action { SummonMob => true, _ => false };
    assert(r_z.ok && is_sum_z);
    assert(r_z.target_name == "zombie" && r_z.extra_text == "minecraft:zombie");
    assert(abs(r_z.fx - 5.5) < 0.0001 && abs(r_z.fy - 64.0) < 0.0001 && abs(r_z.fz - 5.5) < 0.0001);

    var mobs = mob::Store {};
    let z_eid = mob::spawn_by_name(mobs, r_z.target_name, r_z.fx, r_z.fy, r_z.fz);
    let z_idx = mob::find_by_entity_id(mobs, z_eid);
    assert(z_idx >= 0);
    assert(mobs.mobs[z_idx].species == mob::MOB_ZOMBIE);
    assert(java_packets::mob_kind_to_java_type(mobs.mobs[z_idx].kind) == 154);

    // Negative integer coords center toward +0.5 (block -3 -> -2.5, block -1 -> -0.5)
    let r_neg = command::dispatch("Steve", false, "/summon zombie -3 64 -1", w, pmgr, perms);
    assert(r_neg.ok && abs(r_neg.fx - -2.5) < 0.0001 && abs(r_neg.fy - 64.0) < 0.0001 && abs(r_neg.fz - -0.5) < 0.0001);

    // Explicit decimal coords and relative (~) coords are NOT centered
    let r_dec = command::dispatch("Steve", false, "/summon zombie 5.0 64 5.25", w, pmgr, perms);
    assert(r_dec.ok && abs(r_dec.fx - 5.0) < 0.0001 && abs(r_dec.fy - 64.0) < 0.0001 && abs(r_dec.fz - 5.25) < 0.0001);

    let r_rel = command::dispatch("Steve", false, "/summon minecraft:zombie ~2 ~ ~-1", w, pmgr, perms);
    assert(r_rel.ok && r_rel.target_name == "zombie");
    assert(abs(r_rel.fx - 12.0) < 0.0001 && abs(r_rel.fy - 64.0) < 0.0001 && abs(r_rel.fz - 19.0) < 0.0001);

    // Verify other summonable mobs resolve to exact Java 26.3 protocol IDs (creeper=32, skeleton=118, pig=101)
    let r_cr = command::dispatch("Steve", false, "/summon creeper 2 64 0", w, pmgr, perms);
    assert(r_cr.ok && r_cr.target_name == "creeper" && abs(r_cr.fx - 2.5) < 0.0001 && abs(r_cr.fz - 0.5) < 0.0001);
    let cr_idx = mob::find_by_entity_id(mobs, mob::spawn_by_name(mobs, r_cr.target_name, r_cr.fx, r_cr.fy, r_cr.fz));
    assert(cr_idx >= 0 && java_packets::mob_kind_to_java_type(mobs.mobs[cr_idx].kind) == 32);

    let r_sk = command::dispatch("Steve", false, "/summon skeleton 0 64 0", w, pmgr, perms);
    assert(r_sk.ok && r_sk.target_name == "skeleton");
    let sk_idx = mob::find_by_entity_id(mobs, mob::spawn_by_name(mobs, r_sk.target_name, r_sk.fx, r_sk.fy, r_sk.fz));
    assert(sk_idx >= 0 && java_packets::mob_kind_to_java_type(mobs.mobs[sk_idx].kind) == 118);

    let r_pg = command::dispatch("Steve", false, "/summon pig 0 64 0", w, pmgr, perms);
    assert(r_pg.ok && r_pg.target_name == "pig");
    let pg_idx = mob::find_by_entity_id(mobs, mob::spawn_by_name(mobs, r_pg.target_name, r_pg.fx, r_pg.fy, r_pg.fz));
    assert(pg_idx >= 0 && java_packets::mob_kind_to_java_type(mobs.mobs[pg_idx].kind) == 101);

    // /effect give Steve clear must be rejected (not fall through to clear)
    let ef_bad = command::dispatch("Steve", false, "/effect give Steve clear", w, pmgr, perms);
    assert(!ef_bad.ok);
}

fn test_tick_freeze_step_rate_and_packets() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "Gamemaster", version::Edition.Java, 0.0, 64.0, 0.0, 1);
    let _ = player::spawn_player(pmgr, "Admin", version::Edition.Java, 0.0, 64.0, 0.0, 2);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Gamemaster", permission::OP_LEVEL_GAMEMASTER);
    permission::set_op_level(perms, "Admin", permission::OP_LEVEL_ADMIN);

    // Registry lookup
    let sp, ok_sp = command::find_spec("tick");
    assert(ok_sp && sp.name == "tick" && sp.op_level == 3);

    // RBAC: OP level 2 denied, OP level 3 allowed
    let r_deny = command::dispatch("Gamemaster", false, "/tick freeze", w, pmgr, perms);
    assert(!r_deny.ok);
    let r_query0 = command::dispatch("Admin", false, "/tick query", w, pmgr, perms);
    assert(r_query0.ok && !w.tick_frozen);

    // Normal world ticking advances age & daytime
    let age0 = w.age;
    let day0 = w.daytime;
    world::tick(w);
    assert(w.age == age0 + 1 && w.daytime == day0 + 1);

    // /tick step while unfrozen is rejected
    let r_step_err = command::dispatch("Admin", false, "/tick step 5", w, pmgr, perms);
    assert(!r_step_err.ok);

    // /tick freeze pauses world::tick
    let r_frz = command::dispatch("Admin", false, "/tick freeze", w, pmgr, perms);
    let is_tc_frz = match r_frz.action { TickChange => true, _ => false };
    assert(r_frz.ok && is_tc_frz && w.tick_frozen && world::is_simulation_paused(w));
    assert(r_frz.output == "The game is frozen");
    let age_frozen = w.age;
    let day_frozen = w.daytime;
    for _ in 5 { world::tick(w); }
    assert(w.age == age_frozen && w.daytime == day_frozen);

    // /tick step (default = 1) advances exactly 1 tick then re-pauses
    let r_step1 = command::dispatch("Admin", false, "/tick step", w, pmgr, perms);
    assert(r_step1.ok && r_step1.arg_i32 == 1 && w.tick_step_remaining == 1 && !world::is_simulation_paused(w));
    world::tick(w);
    world::tick(w);
    world::tick(w);
    assert(w.age == age_frozen + 1 && w.daytime == day_frozen + 1);
    assert(w.tick_step_remaining == 0 && world::is_simulation_paused(w));

    // /tick step 5 advances exactly 5 ticks then pauses again
    let r_step5 = command::dispatch("Admin", false, "/tick step 5", w, pmgr, perms);
    assert(r_step5.ok && r_step5.arg_i32 == 5 && w.tick_step_remaining == 5);
    for _ in 8 { world::tick(w); }
    assert(w.age == age_frozen + 6 && w.tick_step_remaining == 0 && world::is_simulation_paused(w));

    // /tick step 2s = 40 ticks, then /tick step stop cancels remaining steps
    let r_step2s = command::dispatch("Admin", false, "/tick step 2s", w, pmgr, perms);
    assert(r_step2s.ok && w.tick_step_remaining == 40);
    world::tick(w);
    assert(w.tick_step_remaining == 39);
    let r_stop = command::dispatch("Admin", false, "/tick step stop", w, pmgr, perms);
    assert(r_stop.ok && w.tick_step_remaining == 0 && r_stop.output == "Stopped stepping");
    let r_stop2 = command::dispatch("Admin", false, "/tick step stop", w, pmgr, perms);
    assert(!r_stop2.ok);

    // /tick rate validation & interval calculation
    let r_rate_low = command::dispatch("Admin", false, "/tick rate 0.5", w, pmgr, perms);
    assert(!r_rate_low.ok);
    let r_rate_hi = command::dispatch("Admin", false, "/tick rate 10001", w, pmgr, perms);
    assert(!r_rate_hi.ok);
    let r_rate40 = command::dispatch("Admin", false, "/tick rate 40", w, pmgr, perms);
    assert(r_rate40.ok && abs((w.tick_rate as f64) - 40.0) < 0.001);
    assert(world::tick_interval_ns(w) == 25000000);

    // /tick unfreeze resumes normal ticking
    let r_unfrz = command::dispatch("Admin", false, "/tick unfreeze", w, pmgr, perms);
    assert(r_unfrz.ok && !w.tick_frozen && r_unfrz.output == "The game is running normally");
    let age_before_resume = w.age;
    world::tick(w);
    assert(w.age == age_before_resume + 1);

    // /tick sprint 10 sets tick_interval_ns to 0 and decrements on each tick; /tick sprint stop cancels
    let r_spr = command::dispatch("Admin", false, "/tick sprint 10", w, pmgr, perms);
    assert(r_spr.ok && w.tick_sprint_remaining == 10 && world::tick_interval_ns(w) == 0);
    world::tick(w);
    assert(w.tick_sprint_remaining == 9);
    let r_spr_stop = command::dispatch("Admin", false, "/tick sprint stop", w, pmgr, perms);
    assert(r_spr_stop.ok && w.tick_sprint_remaining == 0 && world::tick_interval_ns(w) == 25000000);

    // Verify Java 26.3 TickingState (0x82 = 130) & TickingStep (0x83 = 131) packet encoding
    var wire_state: u8[>..] = [];
    java_packets::encode_ticking_state(wire_state, 20.0, true);
    // Framed: VarInt(len=7) + VarInt(130 -> 0x82, 0x01) + f32be(20.0 -> 0x41,0xA0,0x00,0x00) + bool(1)
    assert(wire_state.len == 8);
    assert(wire_state[0] == 7 && wire_state[1] == 0x82 && wire_state[2] == 0x01);
    assert(wire_state[3] == 0x41 && wire_state[4] == 0xA0 && wire_state[5] == 0x00 && wire_state[6] == 0x00 && wire_state[7] == 1);

    var wire_step: u8[>..] = [];
    java_packets::encode_ticking_step(wire_step, 5);
    // Framed: VarInt(len=3) + VarInt(131 -> 0x83, 0x01) + VarInt(5)
    assert(wire_step.len == 4);
    assert(wire_step[0] == 3 && wire_step[1] == 0x83 && wire_step[2] == 0x01 && wire_step[3] == 5);
}

fn test_pl8_brigadier_parser() {
    // Boolean parser (strict Brigadier true/false)
    let b1, ok_b1 = command::parse_bool("true");
    assert(ok_b1 && b1);
    let b2, ok_b2 = command::parse_bool("false");
    assert(ok_b2 && !b2);
    let _, ok_b3 = command::parse_bool("True");
    assert(!ok_b3);
    let _, ok_b4 = command::parse_bool("1");
    assert(!ok_b4);

    // Bounded int/float/double range parsers
    let iv, ok_iv = command::parse_i32_bounded("42", 0, 100);
    assert(ok_iv && iv == 42);
    let _, ok_iv_lo = command::parse_i32_bounded("-1", 0, 100);
    assert(!ok_iv_lo);
    let _, ok_iv_hi = command::parse_i32_bounded("101", 0, 100);
    assert(!ok_iv_hi);

    let fv, ok_fv = command::parse_f32_bounded("1.5", 0.0, 2.0);
    assert(ok_fv && abs((fv as f64) - 1.5) < 0.001);
    let _, ok_fv_hi = command::parse_f32_bounded("2.5", 0.0, 2.0);
    assert(!ok_fv_hi);

    let dv, ok_dv = command::parse_f64_bounded("-12.25", -20.0, 20.0);
    assert(ok_dv && abs(dv - -12.25) < 0.0001);
    let _, ok_dv_bad = command::parse_f64_bounded("abc", -20.0, 20.0);
    assert(!ok_dv_bad);

    // Resource locations
    let rl1, ok_rl1 = command::parse_resource_location("stone");
    assert(ok_rl1 && rl1.ns == "minecraft" && rl1.path == "stone");
    let rl2, ok_rl2 = command::parse_resource_location("custom_ns:blocks/oak_log.v2-1");
    assert(ok_rl2 && rl2.ns == "custom_ns" && rl2.path == "blocks/oak_log.v2-1");
    let _, ok_rl_bad1 = command::parse_resource_location("Minecraft:Stone");
    assert(!ok_rl_bad1);
    let _, ok_rl_bad2 = command::parse_resource_location("a:b:c");
    assert(!ok_rl_bad2);
    let _, ok_rl_bad3 = command::parse_resource_location("minecraft:");
    assert(!ok_rl_bad3);

    // Local ^ coordinates & mixed-coordinate rejection
    // Yaw=0 (facing +Z South), Pitch=0: ^1=East(+X), ^0=Up(+Y), ^5=Forward(+Z)
    let lx1, ly1, lz1, ok_l1 = command::parse_vec3_coords("^1", "^2", "^5", 10.0, 64.0, 20.0, 0.0, 0.0, false);
    assert(ok_l1 && abs(lx1 - 11.0) < 0.001 && abs(ly1 - 66.0) < 0.001 && abs(lz1 - 25.0) < 0.001);
    // Yaw=90 (facing -X West), Pitch=0: ^2=Left(+Z South), ^0=Up, ^4=Forward(-X West)
    let lx2, ly2, lz2, ok_l2 = command::parse_vec3_coords("^2", "^", "^4", 10.0, 64.0, 20.0, 90.0, 0.0, false);
    assert(ok_l2 && abs(lx2 - 6.0) < 0.001 && abs(ly2 - 64.0) < 0.001 && abs(lz2 - 22.0) < 0.001);
    // Mixing ^ and ~ or absolute MUST fail
    let _, _, _, ok_mix = command::parse_vec3_coords("^1", "~", "0", 0.0, 64.0, 0.0, 0.0, 0.0, false);
    assert(!ok_mix);

    // Quoted strings with escapes
    let qs1, ok_qs1 = command::parse_quoted_string("\"hello \\\"world\\\"\"");
    assert(ok_qs1 && qs1 == "hello \"world\"");
    let qs2, ok_qs2 = command::parse_quoted_string("'single \\'quoted\\''");
    assert(ok_qs2 && qs2 == "single 'quoted'");
    let _, ok_qs_bad = command::parse_quoted_string("\"unterminated");
    assert(!ok_qs_bad);

    // Block predicates
    let bp1, ok_bp1 = command::parse_block_predicate("minecraft:stone");
    assert(ok_bp1 && !bp1.is_tag && bp1.block_id == blocks::STONE);
    let bp2, ok_bp2 = command::parse_block_predicate("oak_planks[facing=north,half=top]{Custom:1b}");
    assert(ok_bp2 && bp2.has_props && bp2.prop_count == 2 && bp2.has_nbt);
    let bp3, ok_bp3 = command::parse_block_predicate("#minecraft:logs");
    assert(ok_bp3 && bp3.is_tag && bp3.id.path == "logs");
    let _, ok_bp_bad = command::parse_block_predicate("minecraft:nonexistent_block_xyz");
    assert(!ok_bp_bad);

    // Item predicates
    let ip1, ok_ip1 = command::parse_item_predicate("minecraft:diamond_sword[damage=5]");
    assert(ok_ip1 && !ip1.is_tag && ip1.item_id != item::ITEM_AIR && ip1.has_components);
    let ip2, ok_ip2 = command::parse_item_predicate("#minecraft:planks");
    assert(ok_ip2 && ip2.is_tag && ip2.id.path == "planks");
    let _, ok_ip_bad = command::parse_item_predicate("minecraft:nonexistent_item_xyz");
    assert(!ok_ip_bad);

    // SNBT validation
    let sk1, ok_sk1 = command::parse_snbt("{Health:20.0f,Invulnerable:1b,Tags:[\"boss\",\"arena\"],Pos:[I;1,2,3]}");
    let is_cmp = match sk1 { Compound => true, _ => false };
    assert(ok_sk1 && is_cmp);
    let sk2, ok_sk2 = command::parse_snbt("[B;1b,0b,1b]");
    let is_ba = match sk2 { ByteArray => true, _ => false };
    assert(ok_sk2 && is_ba);
    let _, ok_sk_bad = command::parse_snbt("{unclosed:[1,2}");
    assert(!ok_sk_bad);

    // Tokenizer keeps bracketed selectors & SNBT with spaces intact
    let toks = command::tokenize_args("execute if entity @e[type=zombie, limit=1] run say \"hi there\"");
    assert(toks.tokens.len == 7);
    assert(toks.tokens[3] == "@e[type=zombie, limit=1]");
    assert(toks.tokens[6] == "hi there");
}

fn test_pl8_selectors_26_3() {
    command::reset_selector_meta();
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Java, 8.0, 64.0, 0.0, 1);
    let b_idx = player::spawn_player(pmgr, "Bob", version::Edition.Java, 25.0, 64.0, 0.0, 0);
    pmgr.players[s_idx].yaw = 0.0;
    pmgr.players[s_idx].pitch = 0.0;
    pmgr.players[a_idx].yaw = 170.0;
    pmgr.players[a_idx].pitch = -30.0;
    pmgr.players[b_idx].yaw = -170.0;
    pmgr.players[b_idx].pitch = 45.0;

    // Tags & Teams
    command::add_entity_tag("Alex", "vip");
    command::add_entity_tag("Bob", "runner");
    command::set_entity_team("Alex", "red");
    command::set_entity_team("Bob", "blue");

    // Java 26.3 @n (nearest single entity)
    let tn, ok_tn = command::resolve_targets(pmgr, "Steve", "@n");
    assert(ok_tn && tn.indices.len == 1 && tn.indices[0] == s_idx);
    let tn_not, ok_tn2 = command::resolve_targets(pmgr, "Steve", "@n[name=!Steve]");
    assert(ok_tn2 && tn_not.indices.len == 1 && tn_not.indices[0] == a_idx);

    // Volume box x/y/z + dx/dy/dz
    let t_box, ok_box = command::resolve_targets(pmgr, "Steve", "@a[x=5,y=63,z=-2,dx=5,dy=3,dz=4]");
    assert(ok_box && t_box.indices.len == 1 && t_box.indices[0] == a_idx);
    let t_neg_box, ok_nbox = command::resolve_targets(pmgr, "Steve", "@a[x=10,y=64,z=0,dx=-5,dy=0,dz=0]");
    assert(ok_nbox && t_neg_box.indices.len == 1 && t_neg_box.indices[0] == a_idx);

    // tag / !tag / empty tag= / tag=!
    let t_vip, ok_vip = command::resolve_targets(pmgr, "Steve", "@a[tag=vip]");
    assert(ok_vip && t_vip.indices.len == 1 && t_vip.indices[0] == a_idx);
    let t_nvip, ok_nvip = command::resolve_targets(pmgr, "Steve", "@a[tag=!vip]");
    assert(ok_nvip && t_nvip.indices.len == 2);
    let t_notag, ok_nt = command::resolve_targets(pmgr, "Steve", "@a[tag=]");
    assert(ok_nt && t_notag.indices.len == 1 && t_notag.indices[0] == s_idx);
    let t_anytag, ok_at = command::resolve_targets(pmgr, "Steve", "@a[tag=!]");
    assert(ok_at && t_anytag.indices.len == 2);

    // team / !team / empty team= / team=!
    let t_red, ok_red = command::resolve_targets(pmgr, "Steve", "@a[team=red]");
    assert(ok_red && t_red.indices.len == 1 && t_red.indices[0] == a_idx);
    let t_nred, ok_nred = command::resolve_targets(pmgr, "Steve", "@a[team=!red]");
    assert(ok_nred && t_nred.indices.len == 2);
    let t_noteam, ok_ntm = command::resolve_targets(pmgr, "Steve", "@a[team=]");
    assert(ok_ntm && t_noteam.indices.len == 1 && t_noteam.indices[0] == s_idx);
    let t_anyteam, ok_atm = command::resolve_targets(pmgr, "Steve", "@a[team=!]");
    assert(ok_atm && t_anyteam.indices.len == 2);

    // x_rotation (pitch) & y_rotation (yaw, including wrap-around 135..-135)
    let t_xr, ok_xr = command::resolve_targets(pmgr, "Steve", "@a[x_rotation=-40..-10]");
    assert(ok_xr && t_xr.indices.len == 1 && t_xr.indices[0] == a_idx);
    let t_yr_wrap, ok_yrw = command::resolve_targets(pmgr, "Steve", "@a[y_rotation=135..-135]");
    assert(ok_yrw && t_yr_wrap.indices.len == 2);
    let t_yr_0, ok_yr0 = command::resolve_targets(pmgr, "Steve", "@a[y_rotation=-10..10]");
    assert(ok_yr0 && t_yr_0.indices.len == 1 && t_yr_0.indices[0] == s_idx);

    // Negated gamemode & negated type
    let t_ngm, ok_ngm = command::resolve_targets(pmgr, "Steve", "@a[gamemode=!creative]");
    assert(ok_ngm && t_ngm.indices.len == 2);
    let t_ntype, ok_ntype = command::resolve_targets(pmgr, "Steve", "@e[type=!player]");
    assert(ok_ntype && t_ntype.indices.len == 0);
}

fn test_pl8_execute_subcommands() {
    command::reset_scores();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26377);
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Java, 12.0, 64.0, 4.0, 0);
    pmgr.players[a_idx].xp_state.level = 9;
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);
    permission::set_op_level(perms, "Alex", permission::OP_LEVEL_GAMEMASTER);

    // execute as <target> run ...
    let e_as = command::dispatch("Steve", false, "/execute as Alex run gamemode creative @s", w, pmgr, perms);
    assert(e_as.ok && pmgr.players[a_idx].gamemode == 1 && pmgr.players[s_idx].gamemode == 0);

    // execute at <target> run setblock ~ ~1 ~ stone (does NOT move Steve)
    let e_at = command::dispatch("Steve", false, "/execute at Alex run setblock ~ ~1 ~ stone", w, pmgr, perms);
    assert(e_at.ok && world::get_block(w, 12, 65, 4) == blocks::STONE);
    assert(abs(pmgr.players[s_idx].x - 0.0) < 0.001);

    // execute positioned + rotated + local ^ coords
    let e_pos = command::dispatch(
        "Steve",
        false,
        "/execute positioned 20 70 20 rotated 0 0 run setblock ^ ^ ^3 gold_block",
        w,
        pmgr,
        perms,
    );
    let gold_id = blocks::id_by_name("gold_block");
    let iron_id = blocks::id_by_name("iron_block");
    let em_id = blocks::id_by_name("emerald_block");
    assert(e_pos.ok && world::get_block(w, 20, 70, 23) == gold_id);

    // execute facing + anchored eyes + align xyz
    let e_face = command::dispatch(
        "Steve",
        false,
        "/execute positioned 10 70 10 facing 10 70 20 run setblock ^ ^ ^2 iron_block",
        w,
        pmgr,
        perms,
    );
    assert(e_face.ok && world::get_block(w, 10, 70, 12) == iron_id);

    let e_align = command::dispatch(
        "Steve",
        false,
        "/execute positioned 10.8 70.9 10.3 align xyz anchored eyes run setblock ~ ~ ~ emerald_block",
        w,
        pmgr,
        perms,
    );
    assert(e_align.ok && world::get_block(w, 10, 70, 10) == em_id);

    // execute in <dimension> + if/unless dimension
    let e_dim1 = command::dispatch("Steve", false, "/execute in minecraft:the_nether if dimension minecraft:the_nether", w, pmgr, perms);
    assert(e_dim1.ok && e_dim1.arg_i32 == 1);
    let e_dim2 = command::dispatch("Steve", false, "/execute in minecraft:the_nether unless dimension minecraft:overworld", w, pmgr, perms);
    assert(e_dim2.ok && e_dim2.arg_i32 == 1);
    let e_dim3 = command::dispatch("Steve", false, "/execute in minecraft:the_nether if dimension minecraft:overworld", w, pmgr, perms);
    assert(!e_dim3.ok && e_dim3.arg_i32 == 0);

    // execute if/unless block & blocks
    let e_blk1 = command::dispatch("Steve", false, "/execute if block 20 70 23 gold_block", w, pmgr, perms);
    assert(e_blk1.ok && e_blk1.arg_i32 == 1);
    let e_blk2 = command::dispatch("Steve", false, "/execute unless block 20 70 23 stone", w, pmgr, perms);
    assert(e_blk2.ok && e_blk2.arg_i32 == 1);
    let e_blks1 = command::dispatch("Steve", false, "/execute if blocks 20 70 23 20 70 23 20 70 23 all", w, pmgr, perms);
    assert(e_blks1.ok && e_blks1.arg_i32 == 1);
    let e_blks2 = command::dispatch("Steve", false, "/execute if blocks 20 70 23 20 70 23 10 70 12 all", w, pmgr, perms);
    assert(!e_blks2.ok && e_blks2.arg_i32 == 0);

    // execute if entity
    let e_ent = command::dispatch("Steve", false, "/execute if entity @a[gamemode=creative]", w, pmgr, perms);
    assert(e_ent.ok && e_ent.arg_i32 == 1);

    // execute if score (matches & comparison) + store result/success score
    command::set_score("Steve", "pts", 15);
    command::set_score("Alex", "pts", 10);
    let e_sc1 = command::dispatch("Steve", false, "/execute if score Steve pts matches 10..20", w, pmgr, perms);
    assert(e_sc1.ok && e_sc1.arg_i32 == 1);
    let e_sc2 = command::dispatch("Steve", false, "/execute if score Steve pts > Alex pts", w, pmgr, perms);
    assert(e_sc2.ok && e_sc2.arg_i32 == 1);
    let e_sc3 = command::dispatch("Steve", false, "/execute if score Steve pts < Alex pts", w, pmgr, perms);
    assert(!e_sc3.ok && e_sc3.arg_i32 == 0);

    let e_store_res = command::dispatch("Steve", false, "/execute store result score Steve out run xp query Alex levels", w, pmgr, perms);
    assert(e_store_res.ok);
    let sv, ok_sv = command::get_score("Steve", "out");
    assert(ok_sv && sv == 9);

    let e_store_ok = command::dispatch("Steve", false, "/execute store success score Steve flag if block 20 70 23 gold_block", w, pmgr, perms);
    assert(e_store_ok.ok);
    let fv, ok_fv = command::get_score("Steve", "flag");
    assert(ok_fv && fv == 1);
}

fn test_pl8_damage_command() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26388);
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Java, 5.0, 64.0, 0.0, 0);
    let c_idx = player::spawn_player(pmgr, "Crea", version::Edition.Java, 20.0, 64.0, 0.0, 1);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);
    permission::set_op_level(perms, "Alex", 1);

    // OP level 1 denied, OP level 2 allowed
    assert(!command::dispatch("Alex", false, "/damage Steve 2", w, pmgr, perms).ok);

    // Basic /damage <target> <amount> (defaults to generic)
    let d1 = command::dispatch("Steve", false, "/damage Alex 4", w, pmgr, perms);
    let is_dt = match d1.action { DamageTarget => true, _ => false };
    assert(d1.ok && is_dt && abs((pmgr.players[a_idx].health as f64) - 16.0) < 0.01);
    assert(d1.extra_text == "generic");

    // Invulnerability window blocks second non-bypass hit, cleared allows next
    let d_invuln = command::dispatch("Steve", false, "/damage Alex 4 minecraft:cactus", w, pmgr, perms);
    assert(!d_invuln.ok);
    pmgr.players[a_idx].invuln_ticks = 0;

    // Creative player blocked by normal damage, hit by out_of_world
    assert(!command::dispatch("Steve", false, "/damage Crea 5 generic", w, pmgr, perms).ok);
    let d_void = command::dispatch("Steve", false, "/damage Crea 5 minecraft:out_of_world", w, pmgr, perms);
    assert(d_void.ok && abs((pmgr.players[c_idx].health as f64) - 15.0) < 0.01);

    // Fire resistance blocks #minecraft:is_fire
    assert(command::dispatch("Steve", false, "/effect give Alex fire_resistance 10 0", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/damage Alex 4 in_fire", w, pmgr, perms).ok);

    // /damage ... at <x> <y> <z> (including relative coords)
    let d_at = command::dispatch("Steve", false, "/damage Alex 2 magic at ~3 ~ ~-1", w, pmgr, perms);
    assert(d_at.ok && abs(d_at.fx - 3.0) < 0.001 && abs(d_at.fy - 64.0) < 0.001 && abs(d_at.fz - -1.0) < 0.001);
    pmgr.players[a_idx].invuln_ticks = 0;

    // /damage ... by <entity> [from <cause>]
    let d_by = command::dispatch("Steve", false, "/damage Alex 2 player_attack by Steve", w, pmgr, perms);
    assert(d_by.ok && pmgr.players[a_idx].last_attacker == "Steve");
    pmgr.players[a_idx].invuln_ticks = 0;

    let d_from = command::dispatch("Steve", false, "/damage Alex 2 arrow by Steve from Crea", w, pmgr, perms);
    assert(d_from.ok && pmgr.players[a_idx].last_attacker == "Crea");

    // Validation errors: unknown type, negative amount, multi-target selector
    assert(!command::dispatch("Steve", false, "/damage Alex 4 fake_damage_type", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/damage Alex -1 generic", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/damage @a 2 generic", w, pmgr, perms).ok);

    // Mob targeting + @n across players and mobs via dispatch_with_mobs
    var mobs = mob::Store {};
    let z_eid = mob::spawn_by_name(mobs, "zombie", 2.0, 64.0, 0.0);
    let z_idx = mob::find_by_entity_id(mobs, z_eid);
    assert(z_idx >= 0);
    let z_hp0 = mobs.mobs[z_idx].health;
    let dm1 = command::dispatch_with_mobs("Steve", false, "/damage @e[type=zombie,limit=1] 5 player_attack by Steve", w, pmgr, mobs, perms);
    assert(dm1.ok && mobs.mobs[z_idx].health < z_hp0);
    mobs.mobs[z_idx].invuln_ticks = 0;

    // @n[type=!player] targets nearest mob; @n targets nearest single entity (Steve at dist 0)
    let dm_n_mob = command::dispatch_with_mobs("Steve", false, "/damage @n[type=!player] 3 generic", w, pmgr, mobs, perms);
    assert(dm_n_mob.ok);
    let dm_n_any = command::dispatch_with_mobs("Steve", false, "/damage @n 2 generic", w, pmgr, mobs, perms);
    assert(dm_n_any.ok && abs((pmgr.players[s_idx].health as f64) - 18.0) < 0.01);
}

fn test_pl9_remaining_26_3_commands() {
    command::reset_pl9_stores();
    command::reset_world_cmd_state();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26309);
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Java, 5.0, 64.0, 0.0, 0);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);

    // /item replace + /enchant + /clear
    let r_item = command::dispatch("Steve", false, "/item replace entity Steve weapon.mainhand with diamond_sword 1", w, pmgr, perms);
    assert(r_item.ok && pmgr.players[s_idx].inventory[0].item_id == item::id_by_name("diamond_sword"));
    // BH-R1-211: armor-only protection cannot enchant a sword; sharpness 5 succeeds and sharpness 6 fails.
    assert(!command::dispatch("Steve", false, "/enchant Steve protection 4", w, pmgr, perms).ok);
    let r_enc = command::dispatch("Steve", false, "/enchant Steve sharpness 5", w, pmgr, perms);
    assert(r_enc.ok);
    assert(!command::dispatch("Steve", false, "/enchant Steve sharpness 6", w, pmgr, perms).ok);
    let r_clr_q = command::dispatch("Steve", false, "/clear Steve diamond_sword 0", w, pmgr, perms);
    assert(r_clr_q.ok && r_clr_q.arg_i32 == 1 && pmgr.players[s_idx].inventory[0].count == 1);
    let r_clr = command::dispatch("Steve", false, "/clear Steve diamond_sword", w, pmgr, perms);
    assert(r_clr.ok && r_clr.arg_i32 == 1 && pmgr.players[s_idx].inventory[0].item_id == item::ITEM_AIR);

    // /spawnpoint & /ride
    let r_sp = command::dispatch("Steve", false, "/spawnpoint Alex 100 72 -50", w, pmgr, perms);
    assert(r_sp.ok && pmgr.players[a_idx].has_respawn_point && abs(pmgr.players[a_idx].respawn_x - 100.0) < 0.01);
    let r_mnt = command::dispatch("Steve", false, "/ride Alex mount Steve", w, pmgr, perms);
    assert(r_mnt.ok && pmgr.players[a_idx].riding_entity_id == pmgr.players[s_idx].entity_id);
    let r_dsm = command::dispatch("Steve", false, "/ride Alex dismount", w, pmgr, perms);
    assert(r_dsm.ok && pmgr.players[a_idx].riding_entity_id == -1);

    // /attribute
    let r_aset = command::dispatch("Steve", false, "/attribute Steve minecraft:max_health base set 30", w, pmgr, perms);
    assert(r_aset.ok && abs((pmgr.players[s_idx].max_health as f64) - 30.0) < 0.01);
    let r_aget = command::dispatch("Steve", false, "/attribute Steve minecraft:max_health get", w, pmgr, perms);
    assert(r_aget.ok && r_aget.arg_i32 == 30);

    // /tag
    assert(command::dispatch("Steve", false, "/tag Alex add runner", w, pmgr, perms).ok);
    let r_tlist = command::dispatch("Steve", false, "/tag Alex list", w, pmgr, perms);
    assert(r_tlist.ok && r_tlist.arg_i32 == 1 && contains_substr(r_tlist.output, "runner"));
    assert(command::dispatch("Steve", false, "/tag Alex remove runner", w, pmgr, perms).ok);

    // /title
    assert(command::dispatch("Steve", false, "/title @a times 5 40 10", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/title Steve title \"Welcome\"", w, pmgr, perms).ok);
    assert(command::g_pl9_store.title_events.len == 3);

    // /scoreboard (objectives + players + setdisplay)
    assert(command::dispatch("Steve", false, "/scoreboard objectives add kills dummy", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/scoreboard objectives setdisplay sidebar kills", w, pmgr, perms).ok);
    assert(command::g_pl9_store.display_sidebar == "kills");
    assert(command::dispatch("Steve", false, "/scoreboard players set Steve kills 10", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/scoreboard players add Steve kills 5", w, pmgr, perms).ok);
    let r_sg = command::dispatch("Steve", false, "/scoreboard players get Steve kills", w, pmgr, perms);
    assert(r_sg.ok && r_sg.arg_i32 == 15);

    // /team
    assert(command::dispatch("Steve", false, "/team add red", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/team modify red color red", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/team modify red friendlyFire false", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/team join red Steve", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/team leave Steve", w, pmgr, perms).ok);

    // /bossbar
    assert(command::dispatch("Steve", false, "/bossbar add minecraft:raid \"Raid\"", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/bossbar set minecraft:raid max 200", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/bossbar set minecraft:raid value 75", w, pmgr, perms).ok);
    let r_bg = command::dispatch("Steve", false, "/bossbar get minecraft:raid value", w, pmgr, perms);
    assert(r_bg.ok && r_bg.arg_i32 == 75);
    assert(command::dispatch("Steve", false, "/bossbar remove minecraft:raid", w, pmgr, perms).ok);

    // /playsound, /stopsound, /particle (incl. ICR-W13-P09-02 minVolume & strict sound source validation)
    assert(command::dispatch("Steve", false, "/playsound minecraft:entity.experience_orb.pickup master @a 0 64 0 1.0 1.2", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/stopsound @a master", w, pmgr, perms).ok);
    assert(command::g_pl9_store.sound_events.len == 4);
    assert(!command::dispatch("Steve", false, "/playsound minecraft:entity.experience_orb.pickup invalid_src @a", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/stopsound @a invalid_src", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/playsound minecraft:entity.experience_orb.pickup blocks @a 0 64 0 1.0 1.0 1.5", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/playsound minecraft:entity.experience_orb.pickup records Steve 100 64 0 1.0 1.0 0.25", w, pmgr, perms).ok);
    let last_ev = command::g_pl9_store.sound_events[command::g_pl9_store.sound_events.len - 1];
    assert(last_ev.source_id == 2 && abs(last_ev.min_volume - 0.25) < 0.001);
    assert(command::dispatch("Steve", false, "/particle minecraft:flame 0 65 0 0.5 0.5 0.5 0.1 10", w, pmgr, perms).ok);
    assert(command::g_pl9_store.particle_events.len == 1 && command::g_pl9_store.particle_events[0].count == 10);

    // /clone (move mode)
    assert(command::dispatch("Steve", false, "/setblock 30 70 30 stone", w, pmgr, perms).ok);
    let r_cl = command::dispatch("Steve", false, "/clone 30 70 30 30 70 30 35 70 35 replace move", w, pmgr, perms);
    assert(r_cl.ok && r_cl.arg_i32 == 1);
    assert(world::get_block(w, 35, 70, 35) == blocks::STONE && world::get_block(w, 30, 70, 30) == blocks::AIR);

    // /worldborder
    assert(command::dispatch("Steve", false, "/worldborder center 10 -20", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/worldborder set 500", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/worldborder add 50", w, pmgr, perms).ok);
    let r_wb = command::dispatch("Steve", false, "/worldborder get", w, pmgr, perms);
    assert(r_wb.ok && r_wb.arg_i32 == 550);

    // /setworldspawn
    let r_ws = command::dispatch("Steve", false, "/setworldspawn 12 80 -8", w, pmgr, perms);
    assert(r_ws.ok && w.spawn_x == 12 && abs(w.spawn_y - 80.0) < 0.01 && w.spawn_z == -8);

    // /data storage
    assert(command::dispatch("Steve", false, "/data merge storage lw:state counter 42", w, pmgr, perms).ok);
    let r_dg = command::dispatch("Steve", false, "/data get storage lw:state counter", w, pmgr, perms);
    assert(r_dg.ok && r_dg.extra_text == "42");
    assert(command::dispatch("Steve", false, "/data remove storage lw:state counter", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data get storage lw:state counter", w, pmgr, perms).ok);
}

fn test_pl10_admin_and_permissions() {
    command::reset_bans();
    command::reset_ip_bans();
    command::reset_admin_state();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26310);
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "P1", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "P2", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "P3", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "P4", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "P1", 1);
    permission::set_op_level(perms, "P2", 2);
    permission::set_op_level(perms, "P3", 3);
    permission::set_op_level(perms, "P4", 4);

    // Spawn protection bypass (op_level >= 1) & bypasses_player_limit + JSON round-trip
    assert(!permission::can_bypass_spawn_protection(perms, "Guest"));
    assert(permission::can_bypass_spawn_protection(perms, "P1"));
    assert(!permission::bypasses_player_limit(perms, "P3"));
    assert(!permission::can_join_when_full(perms, "P3", 20, 20));
    assert(command::dispatch("P3", false, "/perm bypass P3 true", w, pmgr, perms).ok);
    assert(permission::bypasses_player_limit(perms, "P3"));
    assert(permission::can_join_when_full(perms, "P3", 20, 20));

    let tmp_path = "tmp_area11_pl10_perms.json";
    let _ = delete_file(tmp_path);
    assert(permission::save_file(perms, tmp_path));
    var reloaded = permission::Engine {};
    assert(permission::load_file(reloaded, tmp_path));
    assert(permission::bypasses_player_limit(reloaded, "P3"));
    assert(!permission::bypasses_player_limit(reloaded, "P2"));
    let _ = delete_file(tmp_path);

    // /list & /list uuids
    let r_list = command::dispatch("P1", false, "/list uuids", w, pmgr, perms);
    assert(r_list.ok && r_list.arg_i32 == 4 && contains_substr(r_list.output, "eid="));

    // /ban-ip, /pardon-ip, /banlist (OP level 3)
    assert(!command::dispatch("P2", false, "/ban-ip 192.0.2.10 spam", w, pmgr, perms).ok);
    let r_bip = command::dispatch("P3", false, "/ban-ip 192.0.2.10 spam", w, pmgr, perms);
    assert(r_bip.ok && command::is_ip_banned("192.0.2.10"));
    assert(!command::dispatch("P3", false, "/ban-ip not-an-ip", w, pmgr, perms).ok);
    assert(!command::dispatch("P3", false, "/ban-ip 192.0.2.10 dup", w, pmgr, perms).ok);

    let r_bl_ips = command::dispatch("P3", false, "/banlist ips", w, pmgr, perms);
    assert(r_bl_ips.ok && r_bl_ips.arg_i32 == 1 && contains_substr(r_bl_ips.output, "192.0.2.10"));
    assert(command::dispatch("P3", false, "/ban P1 grief", w, pmgr, perms).ok);
    let r_bl_pl = command::dispatch("P3", false, "/banlist players", w, pmgr, perms);
    assert(r_bl_pl.ok && r_bl_pl.arg_i32 == 1 && contains_substr(r_bl_pl.output, "p1"));

    assert(command::dispatch("P3", false, "/pardon-ip 192.0.2.10", w, pmgr, perms).ok);
    assert(!command::is_ip_banned("192.0.2.10"));
    assert(!command::dispatch("P3", false, "/pardon-ip 192.0.2.10", w, pmgr, perms).ok);

    // /whitelist reload
    assert(command::dispatch("P3", false, "/whitelist reload", w, pmgr, perms).ok);

    // /reload (OP level 2)
    assert(!command::dispatch("P1", false, "/reload", w, pmgr, perms).ok);
    let r_rel = command::dispatch("P2", false, "/reload", w, pmgr, perms);
    assert(r_rel.ok && r_rel.arg_i32 == 1);

    // /save-all, /save-off, /save-on, /perf (OP level 4)
    assert(!command::dispatch("P3", false, "/save-all", w, pmgr, perms).ok);
    let r_sa = command::dispatch("P4", false, "/save-all flush", w, pmgr, perms);
    assert(r_sa.ok && r_sa.arg_i32 == 2 && command::g_admin_save_requests == 1);
    assert(!command::dispatch("P4", false, "/save-on", w, pmgr, perms).ok);
    assert(command::dispatch("P4", false, "/save-off", w, pmgr, perms).ok && !command::g_autosave_enabled);
    assert(command::dispatch("P4", false, "/save-on", w, pmgr, perms).ok && command::g_autosave_enabled);

    assert(!command::dispatch("P3", false, "/perf start", w, pmgr, perms).ok);
    assert(command::dispatch("P4", false, "/perf start", w, pmgr, perms).ok && command::g_perf_running);
    assert(!command::dispatch("P4", false, "/perf start", w, pmgr, perms).ok);
    assert(command::dispatch("P4", false, "/perf stop", w, pmgr, perms).ok && !command::g_perf_running);
}

fn test_w13b_14_vanilla_26_3_command_parity() {
    command::reset_pl9_stores();
    command::reset_parity_stores();
    command::reset_scores();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 1);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Java, 10.0, 64.0, 0.0, 2);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_OWNER);

    // 1. Vanilla redirect aliases: /experience, /teleport, /tell, /w
    assert(command::dispatch("Steve", false, "/experience set @s 5 levels", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/experience query @s levels", w, pmgr, perms).arg_i32 == 5);
    assert(command::dispatch("Steve", false, "/teleport @s 4 65 6", w, pmgr, perms).ok);
    assert(abs(pmgr.players[s_idx].x - 4.0) < 0.001 && abs(pmgr.players[s_idx].z - 6.0) < 0.001);
    assert(command::dispatch("Alex", false, "/tell Steve hello", w, pmgr, perms).ok);
    assert(command::dispatch("Alex", false, "/w Steve whisper", w, pmgr, perms).ok);

    // 2. /teammsg & /tm
    assert(!command::dispatch("Alex", false, "/teammsg no team yet", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/team add red", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/team join red Steve", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/team join red Alex", w, pmgr, perms).ok);
    let tm1 = command::dispatch("Alex", false, "/teammsg rally at base", w, pmgr, perms);
    assert(tm1.ok && tm1.arg_i32 == 2 && contains_substr(tm1.output, "rally at base"));
    let tm2 = command::dispatch("Steve", false, "/tm on my way", w, pmgr, perms);
    assert(tm2.ok && tm2.arg_i32 == 2 && contains_substr(tm2.output, "on my way"));

    // 3. /tellraw
    let tr1 = command::dispatch("Steve", false, "/tellraw @s {\"text\":\"hello world\"}", w, pmgr, perms);
    assert(tr1.ok && tr1.arg_i32 == 1 && tr1.extra_text == "hello world");
    assert(!command::dispatch("Steve", false, "/tellraw @s {invalid", w, pmgr, perms).ok);
    assert(!command::dispatch("Alex", false, "/tellraw @s \"denied\"", w, pmgr, perms).ok);

    // 4. /rotate (angles + facing pos + facing entity)
    let rot1 = command::dispatch("Steve", false, "/rotate @s 90 30", w, pmgr, perms);
    assert(rot1.ok && abs(pmgr.players[s_idx].yaw - 90.0) < 0.01 && abs(pmgr.players[s_idx].pitch - 30.0) < 0.01);
    let rot2 = command::dispatch("Steve", false, "/rotate @s ~10 ~-15", w, pmgr, perms);
    assert(rot2.ok && abs(pmgr.players[s_idx].yaw - 100.0) < 0.01 && abs(pmgr.players[s_idx].pitch - 15.0) < 0.01);
    assert(command::dispatch("Steve", false, "/rotate @s facing 10 64 10", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/rotate @s facing entity Alex eyes", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/rotate @a 0 0", w, pmgr, perms).ok);

    // 5. /spreadplayers
    let sp1 = command::dispatch("Steve", false, "/spreadplayers 0 0 2 16 false @a", w, pmgr, perms);
    assert(sp1.ok && sp1.arg_i32 == 2);
    assert(abs(pmgr.players[s_idx].x) <= 17.0 && abs(pmgr.players[s_idx].z) <= 17.0);
    assert(command::dispatch("Steve", false, "/spreadplayers 0 0 1 8 under 80 false @s", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/spreadplayers 0 0 10 5 false @s", w, pmgr, perms).ok);

    // 6. /spectate
    assert(!command::dispatch("Steve", false, "/spectate Alex Steve", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/gamemode spectator Steve", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/spectate Alex Steve", w, pmgr, perms).ok);
    assert(abs(pmgr.players[s_idx].x - pmgr.players[a_idx].x) < 0.001);
    assert(!command::dispatch("Steve", false, "/spectate Steve Steve", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/spectate", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/gamemode creative Steve", w, pmgr, perms).ok);

    // 7. /trigger + /scoreboard players enable
    assert(command::dispatch("Steve", false, "/scoreboard objectives add menu trigger", w, pmgr, perms).ok);
    assert(!command::dispatch("Alex", false, "/trigger menu", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/scoreboard players enable Alex menu", w, pmgr, perms).ok);
    let trg1 = command::dispatch("Alex", false, "/trigger menu add 5", w, pmgr, perms);
    assert(trg1.ok && trg1.arg_i32 == 5);
    assert(!command::dispatch("Alex", false, "/trigger menu", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/scoreboard players enable Alex menu", w, pmgr, perms).ok);
    let trg2 = command::dispatch("Alex", false, "/trigger menu set 42", w, pmgr, perms);
    assert(trg2.ok && trg2.arg_i32 == 42);

    // 8. /swing, /dialog, /posteffect, /waypoint
    assert(command::dispatch("Steve", false, "/swing @s mainhand", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/swing @a offhand", w, pmgr, perms).arg_i32 == 2);
    assert(!command::dispatch("Steve", false, "/swing @s invalid", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/dialog show @s minecraft:notice", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/dialog clear @s", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/posteffect set @s minecraft:blur", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/posteffect clear @s", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/waypoint modify @s color red", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/waypoint list", w, pmgr, perms).arg_i32 == 1);

    // 9. /forceload
    let fl1 = command::dispatch("Steve", false, "/forceload add 0 0 16 16", w, pmgr, perms);
    assert(fl1.ok && fl1.arg_i32 == 4);
    assert(command::dispatch("Steve", false, "/forceload query 0 0", w, pmgr, perms).arg_i32 == 1);
    assert(command::dispatch("Steve", false, "/forceload query", w, pmgr, perms).arg_i32 == 4);
    assert(command::dispatch("Steve", false, "/forceload remove 0 0", w, pmgr, perms).arg_i32 == 1);
    assert(command::dispatch("Steve", false, "/forceload remove all", w, pmgr, perms).arg_i32 == 3);
    assert(command::dispatch("Steve", false, "/forceload query", w, pmgr, perms).arg_i32 == 0);

    // 10. /random (value, roll, deterministic reset)
    assert(command::dispatch("Steve", false, "/random reset lw:test 777", w, pmgr, perms).ok);
    let r1 = command::dispatch("Steve", false, "/random value 1..100 lw:test", w, pmgr, perms);
    assert(r1.ok && r1.arg_i32 >= 1 && r1.arg_i32 <= 100);
    assert(command::dispatch("Steve", false, "/random reset lw:test 777", w, pmgr, perms).ok);
    let r2 = command::dispatch("Steve", false, "/random value 1..100 lw:test", w, pmgr, perms);
    assert(r2.ok && r2.arg_i32 == r1.arg_i32);
    let r3 = command::dispatch("Steve", false, "/random roll 1..6", w, pmgr, perms);
    assert(r3.ok && r3.arg_i32 >= 1 && r3.arg_i32 <= 6);
    assert(command::dispatch("Steve", false, "/random reset *", w, pmgr, perms).ok);

    // 11. /defaultgamemode, /setidletimeout, /version
    assert(command::dispatch("Steve", false, "/defaultgamemode adventure", w, pmgr, perms).ok);
    assert(command::parity_default_gamemode() == 2);
    assert(command::dispatch("Steve", false, "/setidletimeout 15", w, pmgr, perms).ok);
    assert(command::parity_idle_timeout_minutes() == 15);
    assert(!command::dispatch("Steve", false, "/setidletimeout -5", w, pmgr, perms).ok);
    let ver = command::dispatch("Alex", false, "/version", w, pmgr, perms);
    assert(ver.ok && ver.arg_i32 == 777 && contains_substr(ver.output, "26.3"));

    // 12. /stopwatch, /compute, /return
    assert(command::dispatch("Steve", false, "/stopwatch create lw:bench", w, pmgr, perms).ok);
    w.age += 40;
    let swq = command::dispatch("Steve", false, "/stopwatch query lw:bench 10", w, pmgr, perms);
    assert(swq.ok && swq.arg_i32 == 20);
    assert(command::dispatch("Steve", false, "/stopwatch restart lw:bench", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/stopwatch remove lw:bench", w, pmgr, perms).ok);

    let cmp1 = command::dispatch("Steve", false, "/compute (2 + 3) * 4 - 6 / 2", w, pmgr, perms);
    assert(cmp1.ok && cmp1.arg_i32 == 17);
    assert(!command::dispatch("Steve", false, "/compute 10 / 0", w, pmgr, perms).ok);

    let ret1 = command::dispatch("Steve", false, "/return 42", w, pmgr, perms);
    assert(ret1.ok && ret1.arg_i32 == 42);
    assert(!command::dispatch("Steve", false, "/return fail", w, pmgr, perms).ok);
    let ret2 = command::dispatch("Steve", false, "/return run compute 6 * 7", w, pmgr, perms);
    assert(ret2.ok && ret2.arg_i32 == 42);

    // 13. /function, /schedule, /datapack, /debug, /jfr, /transfer, /fetchprofile, /test, /publish, /unpublish
    assert(!command::dispatch("Steve", false, "/function minecraft:missing", w, pmgr, perms).ok);
    command::parity_register_function("minecraft:hello", "say hi");
    assert(command::dispatch("Steve", false, "/function minecraft:hello", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/schedule function minecraft:hello 5s replace", w, pmgr, perms).arg_i32 == 100);
    assert(command::dispatch("Steve", false, "/schedule clear minecraft:hello", w, pmgr, perms).arg_i32 == 1);
    assert(command::dispatch("Steve", false, "/datapack list enabled", w, pmgr, perms).arg_i32 == 1);
    assert(command::dispatch("Steve", false, "/datapack disable vanilla", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/datapack enable vanilla", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/debug start", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/debug stop", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/jfr start", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/jfr stop", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/transfer play.example.com 25565 @s", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/fetchprofile name Steve", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/test verify", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/publish true creative 25566", w, pmgr, perms).arg_i32 == 25566);
    assert(command::dispatch("Steve", false, "/unpublish", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/unpublish", w, pmgr, perms).ok);

    // 14. Verify wire serialization in CB_PLAY_COMMANDS includes newly registered Vanilla 26.3 commands
    var pkt: u8[>..] = [];
    java_packets::encode_commands_for_level(pkt, 4);
    assert(contains_substr(pkt, "forceload"));
    assert(contains_substr(pkt, "tellraw"));
    assert(contains_substr(pkt, "teammsg"));
    assert(contains_substr(pkt, "rotate"));
    assert(contains_substr(pkt, "spreadplayers"));
    assert(contains_substr(pkt, "random"));
    assert(contains_substr(pkt, "stopwatch"));
    assert(contains_substr(pkt, "compute"));
    assert(contains_substr(pkt, "version"));
    assert(contains_substr(pkt, "transfer"));
    assert(contains_substr(pkt, "unpublish"));
}

fn test_w14_cmd_cap_unpublish_and_root_children_128() {
    // 1. /unpublish is registered in CommandSpec registry (OP 4, optional_args = true)
    let sp, ok_sp = command::find_spec("unpublish");
    assert(ok_sp && sp.name == "unpublish" && sp.op_level == 4 && sp.optional_args);
    assert(command::total_spec_count() == 97);
    assert(command::count_for_op_level(4) == 97);

    // 2. Decode CB_PLAY_COMMANDS wire frame at OP 4 and verify root node has all 97 children
    //    (94/94 Vanilla Java 26.3 + 3 LivingWorld specs) with zero truncation and /unpublish present.
    var pkt: u8[>..] = [];
    java_packets::encode_commands_for_level(pkt, 4);
    assert(contains_substr(pkt, "unpublish"));

    var pos: i64 = 0;
    let frame_len, n0, ok0 = codec::read_i32(pkt, pos);
    assert(ok0 && frame_len > 0);
    pos += n0;
    assert(pos + frame_len == pkt.len);

    let pid, n1, ok1 = codec::read_i32(pkt, pos);
    assert(ok1 && pid == java_packets::CB_PLAY_COMMANDS);
    pos += n1;

    let node_count, n2, ok2 = codec::read_i32(pkt, pos);
    assert(ok2 && node_count > 97);
    pos += n2;

    // Node 0 is root (flags = 0x00), followed by VarInt child count and child indices.
    assert(pos < pkt.len && pkt[pos] == 0x00);
    pos += 1;
    let root_child_count, n3, ok3 = codec::read_i32(pkt, pos);
    assert(ok3 && root_child_count == 97 && root_child_count >= 94);
    pos += n3;

    for _ in root_child_count {
        let child_idx, nc, okc = codec::read_i32(pkt, pos);
        assert(okc && child_idx > 0 && child_idx < node_count);
        pos += nc;
    }

    // 3. Direct JavaCmdNode.children capacity check: 128 children fit cleanly, 129th safely capped.
    var nodes: java_packets::JavaCmdNode[>..] = [];
    nodes.push(java_packets::JavaCmdNode { flags: 0x00, name: "", parser_id: -1, prop_i32: 0, prop_str: "" });
    for _ in 129 {
        let _ = java_packets::jcmd_add_lit(nodes, 0, "cmd", true);
    }
    assert(nodes[0].children.len == 128);
}

fn test_w13_p10_entity_cmd_parity() {
    command::reset_pl9_stores();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26310);
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Java, 10.0, 70.0, -5.0, 0);
    pmgr.players[a_idx].yaw = 90.0;
    pmgr.players[a_idx].pitch = -15.0;
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);

    // 1. /effect clear <targets> <effect> removes only the specified effect
    assert(command::dispatch("Steve", false, "/effect give Steve speed 30 1 true", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/effect give Steve haste 30 0 false", w, pmgr, perms).ok);
    assert(player::has_effect(pmgr.players[s_idx], player::EFFECT_SPEED));
    assert(player::has_effect(pmgr.players[s_idx], player::EFFECT_HASTE));
    let clr_one = command::dispatch("Steve", false, "/effect clear Steve speed", w, pmgr, perms);
    assert(clr_one.ok && !player::has_effect(pmgr.players[s_idx], player::EFFECT_SPEED));
    assert(player::has_effect(pmgr.players[s_idx], player::EFFECT_HASTE));
    // Clearing an effect the target doesn't have fails cleanly
    assert(!command::dispatch("Steve", false, "/effect clear Steve speed", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/effect clear Steve not_an_effect", w, pmgr, perms).ok);

    // 2. /effect give strict validation for duration, amplifier, and hideParticles
    assert(!command::dispatch("Steve", false, "/effect give Steve speed 0 0", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/effect give Steve speed -5 0", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/effect give Steve speed abc 0", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/effect give Steve speed 10 -1", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/effect give Steve speed 10 256", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/effect give Steve speed 10 0 maybe", w, pmgr, perms).ok);

    // 2b. ICR-W13-P10-01/02: /effect give ... infinite ... true & /give potion_contents structured potion_id
    player::clear_effects(pmgr.players[s_idx]);
    let ef_inf = command::dispatch("Steve", false, "/effect give Steve speed infinite 1 true", w, pmgr, perms);
    assert(ef_inf.ok && pmgr.players[s_idx].effects.len == 1);
    assert(pmgr.players[s_idx].effects[0].infinite && !pmgr.players[s_idx].effects[0].show_particles);
    assert(pmgr.players[s_idx].effects[0].duration_ticks == player::EFFECT_DURATION_INFINITE);
    let gv_tm = command::dispatch("Steve", false, "/give Steve minecraft:potion[potion_contents={potion:\"minecraft:turtle_master\"}] 1", w, pmgr, perms);
    let gv_sw = command::dispatch("Steve", false, "/give Steve minecraft:potion[potion_contents={potion:\"minecraft:swiftness\"}] 1", w, pmgr, perms);
    assert(gv_tm.ok && gv_sw.ok);
    var found_tm = false;
    var found_sw = false;
    for sl in pmgr.players[s_idx].inventory {
        if sl.count > 0 && sl.potion_id == 19 { found_tm = true; }
        if sl.count > 0 && sl.potion_id == 13 { found_sw = true; }
    }
    assert(found_tm && found_sw);

    // 3. /tp single-destination check, yaw/pitch copy, fall_distance reset, and rotation args
    assert(!command::dispatch("Steve", false, "/tp @a", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/tp Steve @a", w, pmgr, perms).ok);
    pmgr.players[s_idx].fall_distance = 12.0;
    let tp_ent = command::dispatch("Steve", false, "/tp Steve Alex", w, pmgr, perms);
    assert(tp_ent.ok && abs((pmgr.players[s_idx].yaw as f64) - 90.0) < 0.01 && abs((pmgr.players[s_idx].pitch as f64) - -15.0) < 0.01);
    assert(pmgr.players[s_idx].fall_distance == 0.0);
    let tp_rot = command::dispatch("Steve", false, "/tp Steve 1 65 2 180 45", w, pmgr, perms);
    assert(tp_rot.ok && abs((pmgr.players[s_idx].yaw as f64) - 180.0) < 0.01 && abs((pmgr.players[s_idx].pitch as f64) - 45.0) < 0.01);

    // 4. /attribute defaults, status-effect-aware get, scale, max_health clamp, and base reset
    player::clear_effects(pmgr.players[s_idx]);
    let attr_spd = command::dispatch("Steve", false, "/attribute Steve minecraft:movement_speed base get 100", w, pmgr, perms);
    assert(attr_spd.ok && attr_spd.arg_i32 == 10);
    assert(command::dispatch("Steve", false, "/effect give Steve strength 30 0", w, pmgr, perms).ok);
    let attr_dmg_base = command::dispatch("Steve", false, "/attribute Steve minecraft:attack_damage base get", w, pmgr, perms);
    let attr_dmg_eff = command::dispatch("Steve", false, "/attribute Steve minecraft:attack_damage get", w, pmgr, perms);
    assert(attr_dmg_base.ok && attr_dmg_base.arg_i32 == 1);
    assert(attr_dmg_eff.ok && attr_dmg_eff.arg_i32 == 4);
    pmgr.players[s_idx].health = 20.0;
    let attr_low = command::dispatch("Steve", false, "/attribute Steve minecraft:max_health base set 12", w, pmgr, perms);
    assert(attr_low.ok && abs((pmgr.players[s_idx].max_health as f64) - 12.0) < 0.01 && abs((pmgr.players[s_idx].health as f64) - 12.0) < 0.01);
    let attr_rst = command::dispatch("Steve", false, "/attribute Steve minecraft:max_health base reset", w, pmgr, perms);
    assert(attr_rst.ok && abs((pmgr.players[s_idx].max_health as f64) - 20.0) < 0.01);

    // 5. /kill runs full death finalization (clears effects, sets last_death_pos & pending_death_msg)
    assert(command::dispatch("Steve", false, "/effect give Alex health_boost 30 1", w, pmgr, perms).ok);
    assert(pmgr.players[a_idx].effects.len > 0 && pmgr.players[a_idx].max_health > 20.0);
    let k_res = command::dispatch("Steve", false, "/kill Alex", w, pmgr, perms);
    assert(k_res.ok && !pmgr.players[a_idx].alive && pmgr.players[a_idx].effects.len == 0);
    assert(abs((pmgr.players[a_idx].max_health as f64) - 20.0) < 0.01 && pmgr.players[a_idx].has_last_death);
    assert(pmgr.players[a_idx].pending_death_msg == "Alex fell out of the world");
}

fn make_long_token(target_len: i64, out: u8[>..]&) {
    out.clear();
    let alpha = "abcdefghijklmnopqrstuvwxyz0123456789_";
    for i in target_len {
        out.push(alpha[i % alpha.len]);
    }
}

fn test_w18_t01_long_token_args() {
    // 1. Exact 112-byte max vanilla 26.3 stonecutting recipe advancement ID
    let id112 = "minecraft:recipes/building_blocks/waxed_weathered_cut_copper_stairs_from_waxed_weathered_cut_copper_stonecutting";
    assert(id112.len == 112);
    var cmd112: u8[>..] = [];
    format(cmd112, "/advancement grant @s only ", id112);
    let t112 = command::tokenize_args(cmd112);
    assert(t112.tokens.len == 5);
    assert(t112.tokens[0] == "/advancement" && t112.tokens[1] == "grant" && t112.tokens[2] == "@s" && t112.tokens[3] == "only");
    assert(t112.tokens[4].len == 112 && t112.tokens[4] == id112);

    // 2. Boundary lengths: 96, 97, 112, 160 bytes exact; 200-byte token safely clamped to MAX_ARG_TOKEN_LEN (160)
    let lens: i64[4] = [96, 97, 112, 160];
    var tok_buf:  u8[>..] = [];
    var line_buf: u8[>..] = [];
    for li in lens.len {
        let want_len = lens[li];
        make_long_token(want_len, tok_buf);
        line_buf.clear();
        format(line_buf, "cmd ", tok_buf, " tail");
        let parsed = command::tokenize_args(line_buf);
        assert(parsed.tokens.len == 3);
        assert(parsed.tokens[1].len == want_len && parsed.tokens[1] == tok_buf);
        assert(parsed.tokens[2] == "tail");
    }
    make_long_token(200, tok_buf);
    line_buf.clear();
    format(line_buf, "cmd ", tok_buf, " after");
    let clamped = command::tokenize_args(line_buf);
    assert(clamped.tokens.len == 3);
    assert(clamped.tokens[1].len == command::MAX_ARG_TOKEN_LEN);
    assert(clamped.tokens[1] == tok_buf[0..command::MAX_ARG_TOKEN_LEN]);
    assert(clamped.tokens[2] == "after");

    // 3. Quoted (>96B) token with escape past byte 96 & bracketed/braced SNBT >96B
    var dq_line: u8[>..] = [];
    make_long_token(100, tok_buf);
    format(dq_line, "say \"", tok_buf, "_\\\"ok\\\"_end\" tail");
    let dq = command::tokenize_args(dq_line);
    assert(dq.tokens.len == 3 && dq.tokens[1].len == 109 && dq.tokens[2] == "tail");
    assert(dq.tokens[1][101] == 34 && dq.tokens[1][108] == 100);

    let snbt_line = "/give Steve minecraft:potion[potion_contents={potion:\"minecraft:long_turtle_master\",custom_color:16711680},custom_name='{\"text\":\"Long\"}'] 1";
    let snbt = command::tokenize_args(snbt_line);
    assert(snbt.tokens.len == 4 && snbt.tokens[2].len > 120 && snbt.tokens[3] == "1");
    assert(snbt.tokens[2][snbt.tokens[2].len - 1] == 93);

    // 4. Multiple long tokens in one line + join_args round-trip
    let id97 = "minecraft:recipes/building_blocks/waxed_exposed_cut_copper_from_waxed_exposed_copper_stonecutting";
    let id111 = "minecraft:recipes/building_blocks/polished_blackstone_brick_stairs_from_polished_blackstone_bricks_stonecutting";
    assert(id97.len == 97 && id111.len == 111);
    line_buf.clear();
    format(line_buf, "cmd ", id97, " ", id111, " ", id112);
    let multi = command::tokenize_args(line_buf);
    assert(multi.tokens.len == 4);
    assert(multi.tokens[1] == id97 && multi.tokens[2] == id111 && multi.tokens[3] == id112);
    var joined: u8[>..] = [];
    command::join_args(multi, 1, joined);
    assert(joined.len == 97 + 1 + 111 + 1 + 112);

    // 5. End-to-end /advancement grant @s only <97..112B stonecutting ID> queues full untruncated ID
    command::reset_pl9_stores();
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26318);
    var pmgr = player::Manager {};
    let _s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);
    var drain: command::RecipeAdvEvent[>..] = [];
    command::take_pending_recipe_advancements("Steve", drain);

    let grant112 = command::dispatch("Steve", false, cmd112, w, pmgr, perms);
    assert(grant112.ok && command::has_pending_recipe_advancements());
    var evs: command::RecipeAdvEvent[>..] = [];
    command::take_pending_recipe_advancements("Steve", evs);
    assert(evs.len == 1 && evs[0].granted && evs[0].adv_id.len == 112 && evs[0].adv_id == id112);

    var cmd97: u8[>..] = [];
    format(cmd97, "/advancement grant @s only ", id97);
    let grant97 = command::dispatch("Steve", false, cmd97, w, pmgr, perms);
    assert(grant97.ok && command::has_pending_recipe_advancements());
    command::take_pending_recipe_advancements("Steve", evs);
    assert(evs.len == 1 && evs[0].granted && evs[0].adv_id.len == 97 && evs[0].adv_id == id97);
}

fn test_w18_t02_summon_all_vanilla_26_3_entities() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    w.difficulty = 2; // Normal
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "Steve", version::Edition.Java, 10.0, 64.0, 20.0, 1);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);

    // 1. Complete 161-entry Java 26.3 entity_type bijection (ID -> short name -> ID, with/without minecraft:)
    var mobs = mob::Store {};
    var summonable_count: i32 = 0;
    var vid:              i32 = 0;
    while vid < mob::VANILLA_ENTITY_COUNT {
        let sname = mob::vanilla_entity_short_name(vid);
        assert(sname.len > 0);
        let r_id, r_ok = mob::resolve_vanilla_entity_id(sname);
        assert(r_ok && r_id == vid);

        var full: u8[>..] = [];
        format(full, "minecraft:", sname);
        let rf_id, rf_ok = mob::resolve_vanilla_entity_id(full);
        assert(rf_ok && rf_id == vid);

        var cmd: u8[>..] = [];
        format(cmd, "/summon minecraft:", sname, " 2 64 4");
        let res = command::dispatch("Steve", false, cmd, w, pmgr, perms);
        if mob::is_vanilla_entity_summonable(vid) {
            assert(res.ok);
            let is_sum = match res.action { SummonMob => true, _ => false };
            assert(is_sum);
            assert(res.target_name == sname);
            assert(res.extra_text == full);
            assert(abs(res.fx - 2.5) < 0.0001 && abs(res.fy - 64.0) < 0.0001 && abs(res.fz - 4.5) < 0.0001);
            if vid != 52 {
                // Non-falling_block entities spawn through mob::spawn_by_name with exact vanilla_entity_id
                assert(res.arg_i32 == vid);
                let eid = mob::spawn_by_name(mobs, res.target_name, res.fx, res.fy, res.fz);
                let midx = mob::find_by_entity_id(mobs, eid);
                assert(midx >= 0);
                assert(mobs.mobs[midx].vanilla_entity_id == vid);

                // Verify Java 26.3 AddEntity wire packet encodes the exact entity_type VarInt (never fallback Cow=30)
                var pkt: u8[>..] = [];
                java_packets::encode_spawn_mob(pkt, mobs.mobs[midx]);
                let plen, n0, ok0 = codec::read_i32(pkt, 0);
                assert(ok0 && plen > 0);
                let pid, n1, ok1 = codec::read_i32(pkt, n0);
                assert(ok1 && pid == java_packets::CB_PLAY_SPAWN_ENTITY);
                let wire_eid, n2, ok2 = codec::read_i32(pkt, n0 + n1);
                assert(ok2 && wire_eid == eid);
                let wire_type, _, ok3 = codec::read_i32(pkt, n0 + n1 + n2 + 16); // skip 16-byte UUID
                assert(ok3 && wire_type == vid);
            }
            summonable_count++;
        } else {
            // Non-summonable entities (player=159, fishing_bobber=160) rejected
            assert(!res.ok);
            assert(res.i18n_key == "commands.summon.failed");
        }
        vid++;
    }
    assert(summonable_count == 159);

    // 2. Unknown entity is rejected cleanly
    let r_unk = command::dispatch("Steve", false, "/summon minecraft:not_a_real_entity 0 64 0", w, pmgr, perms);
    assert(!r_unk.ok);

    // 3. Peaceful difficulty rejects hostile mobs (including newly supported ones) and allows non-hostile/non-living
    w.difficulty = 0;
    assert(!command::dispatch("Steve", false, "/summon minecraft:warden 0 64 0", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/summon minecraft:breeze 0 64 0", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/summon minecraft:creaking 0 64 0", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/summon minecraft:wither 0 64 0", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/summon minecraft:allay 0 64 0", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/summon minecraft:copper_golem 0 64 0", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/summon minecraft:acacia_boat 0 64 0", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/summon minecraft:command_block_minecart 0 64 0", w, pmgr, perms).ok);
}

fn test_w19_s06_java_26_3_commands_parity() {
    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat" }, 42);
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    var perms = permission::Engine {};
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_OWNER);
    command::g_parity_store.swing_events.clear();

    // 1. Java 26.3 /item fill (fills empty slot only) and /item override
    let r_fill1 = command::dispatch("Steve", false, "/item fill entity @s hotbar.0 with minecraft:diamond_sword 1", w, pmgr, perms);
    assert(r_fill1.ok && r_fill1.arg_i32 == 1);
    let sword_id = item::id_by_name("minecraft:diamond_sword");
    let apple_id = item::id_by_name("minecraft:apple");
    assert(pmgr.players[idx].inventory[0].item_id == sword_id);
    let r_fill2 = command::dispatch("Steve", false, "/item fill entity @s hotbar.0 with minecraft:apple 4", w, pmgr, perms);
    assert(r_fill2.ok && r_fill2.arg_i32 == 0);
    assert(pmgr.players[idx].inventory[0].item_id == sword_id);
    let r_ovr = command::dispatch("Steve", false, "/item override entity @s hotbar.0 with minecraft:apple 4", w, pmgr, perms);
    assert(r_ovr.ok && r_ovr.arg_i32 == 1);
    assert(pmgr.players[idx].inventory[0].item_id == apple_id && pmgr.players[idx].inventory[0].count == 4);

    // 2. Java 26.3 /execute if|unless slots (exact slot, wildcard hotbar.*, empty slot)
    let r_sl1 = command::dispatch("Steve", false, "/execute if slots entity @s hotbar.0 minecraft:apple run say has_apple", w, pmgr, perms);
    assert(r_sl1.ok && r_sl1.action != command::CommandActionKind.None);
    let r_sl2 = command::dispatch("Steve", false, "/execute if slots entity @s hotbar.* minecraft:apple run say any_hotbar", w, pmgr, perms);
    assert(r_sl2.ok && r_sl2.action != command::CommandActionKind.None);
    let r_sl3 = command::dispatch("Steve", false, "/execute unless slots entity @s hotbar.1 * run say slot1_empty", w, pmgr, perms);
    assert(r_sl3.ok && r_sl3.action != command::CommandActionKind.None);
    let r_sl4 = command::dispatch("Steve", false, "/execute if slots entity @s hotbar.0 minecraft:diamond_sword run say no_sword", w, pmgr, perms);
    assert(r_sl4.action == command::CommandActionKind.None);

    // 3. Guard against short /execute if score args (no OOB panic)
    let r_bad_score = command::dispatch("Steve", false, "/execute if score @s obj", w, pmgr, perms);
    assert(!r_bad_score.ok);

    // 4. Java 26.3 /swing optional duration/animation does NOT reset attack cooldown
    pmgr.players[idx].attack_ticks = 17;
    let r_sw = command::dispatch("Steve", false, "/swing @s mainhand 12 stab", w, pmgr, perms);
    assert(r_sw.ok && command::g_parity_store.swing_events.len == 1);
    assert(command::g_parity_store.swing_events[0].duration_ticks == 12);
    assert(pmgr.players[idx].attack_ticks == 17);
    let r_sw_bad = command::dispatch("Steve", false, "/swing @s mainhand 0", w, pmgr, perms);
    assert(!r_sw_bad.ok);
}

fn count_alive_mobs(mobs: mob::Store&) -> i32 {
    var n: i32 = 0;
    for m in mobs.mobs {
        if m.alive { n++; }
    }
    return n;
}

fn count_alive_drops(ds: drops::Store&) -> i32 {
    var n: i32 = 0;
    for d in ds.items {
        if d.alive { n++; }
    }
    return n;
}

fn count_alive_orbs(ds: drops::Store&) -> i32 {
    var n: i32 = 0;
    for o in ds.orbs {
        if o.alive { n++; }
    }
    return n;
}

fn test_w13_10_kill_selector_parity() {
    command::clear_pending_kill_requests();
    var w = world::World { seed: 77 };
    world::init(w, config::WorldConfig { world_type: "superflat" }, 77);
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Bedrock, 8.0, 64.0, 0.0, 0);
    var perms = permission::Engine {};
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_OWNER);

    // 1. No-arg /kill kills sender; console no-arg /kill fails cleanly
    let r_con = command::dispatch("Console", true, "/kill", w, pmgr, perms);
    assert(!r_con.ok && r_con.action == command::CommandActionKind.None);
    assert(!command::has_pending_kill_requests());

    let r_noarg = command::dispatch("Steve", false, "/kill", w, pmgr, perms);
    assert(r_noarg.ok && r_noarg.action == command::CommandActionKind.KillTarget && r_noarg.arg_i32 == 1);
    assert(r_noarg.i18n_key == "commands.kill.success.single");
    assert(!pmgr.players[s_idx].alive && pmgr.players[a_idx].alive);
    assert(!command::has_pending_kill_requests());

    // 2. /kill @s, /kill <player>, /kill @p, /kill @a
    pmgr.players[s_idx].alive = true;
    pmgr.players[s_idx].health = 20.0;
    let r_self = command::dispatch("Steve", false, "/kill @s", w, pmgr, perms);
    assert(r_self.ok && r_self.arg_i32 == 1 && !pmgr.players[s_idx].alive && pmgr.players[a_idx].alive);

    pmgr.players[s_idx].alive = true;
    pmgr.players[s_idx].health = 20.0;
    let r_name = command::dispatch("Steve", false, "/kill Alex", w, pmgr, perms);
    assert(r_name.ok && r_name.arg_i32 == 1 && pmgr.players[s_idx].alive && !pmgr.players[a_idx].alive);

    pmgr.players[a_idx].alive = true;
    pmgr.players[a_idx].health = 20.0;
    let r_p = command::dispatch("Steve", false, "/kill @p", w, pmgr, perms);
    assert(r_p.ok && r_p.arg_i32 == 1 && !pmgr.players[s_idx].alive && pmgr.players[a_idx].alive);

    pmgr.players[s_idx].alive = true;
    pmgr.players[s_idx].health = 20.0;
    let r_a = command::dispatch("Steve", false, "/kill @a", w, pmgr, perms);
    assert(r_a.ok && r_a.arg_i32 == 2 && r_a.i18n_key == "commands.kill.success.multiple");
    assert(!pmgr.players[s_idx].alive && !pmgr.players[a_idx].alive);

    // 3. /kill @e[type=minecraft:player] fails when zero living players match
    let r_no_pl = command::dispatch("Steve", false, "/kill @e[type=minecraft:player]", w, pmgr, perms);
    assert(!r_no_pl.ok && r_no_pl.action == command::CommandActionKind.None);
    assert(!command::has_pending_kill_requests());

    // Revive players for non-player entity selector tests
    pmgr.players[s_idx].alive = true;
    pmgr.players[s_idx].health = 20.0;
    pmgr.players[a_idx].alive = true;
    pmgr.players[a_idx].health = 20.0;

    // 4. /kill @e[type=!minecraft:player] keeps ALL players alive & queues non-player kill flush
    var mobs = mob::Store {};
    var ds = drops::Store {};
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:zombie", 3.0, 64.0, 0.0, 0);
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:cow", 6.0, 64.0, 0.0, 0);
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:armor_stand", 4.0, 64.0, 2.0, 0);
    let _ = drops::spawn_dim(ds, 0, 2.0, 64.0, 0.0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 });
    let _ = drops::spawn_xp_dim(ds, 0, 7, 5.0, 64.0, 0.0);

    let r_not_pl = command::dispatch("Steve", false, "/kill @e[type=!minecraft:player]", w, pmgr, perms);
    assert(r_not_pl.ok && r_not_pl.action == command::CommandActionKind.KillTarget);
    assert(r_not_pl.arg_i32 == 0 && r_not_pl.extra_text == "@e[type=!minecraft:player]");
    assert(pmgr.players[s_idx].alive && pmgr.players[a_idx].alive);
    assert(command::has_pending_kill_requests());
    let flushed1 = command::flush_pending_kill_requests(mobs, ds);
    assert(flushed1 == 5 && !command::has_pending_kill_requests());
    assert(count_alive_mobs(mobs) == 0 && count_alive_drops(ds) == 0 && count_alive_orbs(ds) == 0);
    assert(pmgr.players[s_idx].alive && pmgr.players[a_idx].alive);

    // 5. /kill @e[type=!player] short form (no minecraft: prefix) behaves identically
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:zombie", 2.0, 64.0, 0.0, 0);
    let _ = drops::spawn_dim(ds, 0, 10.0, 64.0, 0.0, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 2 });
    let _ = drops::spawn_xp_dim(ds, 0, 5, 12.0, 64.0, 0.0);
    let r_not_pl2 = command::dispatch("Steve", false, "/kill @e[type=!player]", w, pmgr, perms);
    assert(r_not_pl2.ok && r_not_pl2.action == command::CommandActionKind.KillTarget);
    assert(pmgr.players[s_idx].alive && pmgr.players[a_idx].alive);
    assert(command::flush_pending_kill_requests(mobs, ds) == 3);
    assert(count_alive_mobs(mobs) == 0 && count_alive_drops(ds) == 0 && count_alive_orbs(ds) == 0);

    // 6. /kill @e[type=minecraft:item,limit=1] and /kill @e[type=item] kill items only
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:cow", 3.0, 64.0, 0.0, 0);
    let _ = drops::spawn_dim(ds, 0, 2.0, 64.0, 0.0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 });
    let _ = drops::spawn_dim(ds, 0, 15.0, 64.0, 0.0, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 3 });
    let _ = drops::spawn_xp_dim(ds, 0, 9, 4.0, 64.0, 0.0);
    let r_item1 = command::dispatch("Steve", false, "/kill @e[type=minecraft:item,limit=1]", w, pmgr, perms);
    assert(r_item1.ok && r_item1.action == command::CommandActionKind.KillTarget);
    assert(command::flush_pending_kill_requests(mobs, ds) == 1);
    assert(count_alive_drops(ds) == 1 && count_alive_mobs(mobs) == 1 && count_alive_orbs(ds) == 1);
    let r_item_all = command::dispatch("Steve", false, "/kill @e[type=item]", w, pmgr, perms);
    assert(r_item_all.ok && r_item_all.action == command::CommandActionKind.KillTarget);
    assert(command::flush_pending_kill_requests(mobs, ds) == 1);
    assert(count_alive_drops(ds) == 0 && count_alive_mobs(mobs) == 1 && count_alive_orbs(ds) == 1);
    assert(pmgr.players[s_idx].alive && pmgr.players[a_idx].alive);

    // 7. /kill @e[type=zombie,distance=..10] honors type, distance, and dimension filtering
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:zombie", 5.0, 64.0, 0.0, 0);  // inside range, dim 0 -> killed
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:zombie", 25.0, 64.0, 0.0, 0); // outside range -> kept
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:zombie", 2.0, 64.0, 0.0, 1);  // different dim -> kept
    let r_z = command::dispatch("Steve", false, "/kill @e[type=zombie,distance=..10]", w, pmgr, perms);
    assert(r_z.ok && r_z.action == command::CommandActionKind.KillTarget);
    assert(command::flush_pending_kill_requests(mobs, ds) == 1);
    assert(count_alive_mobs(mobs) == 3 && count_alive_orbs(ds) == 1); // cow + far zombie + dim1 zombie

    // 8. /kill @e kills living players AND queues cross-dimensional non-player cleanup
    let r_all_e = command::dispatch("Steve", false, "/kill @e", w, pmgr, perms);
    assert(r_all_e.ok && r_all_e.action == command::CommandActionKind.KillTarget);
    assert(r_all_e.arg_i32 == 2 && r_all_e.extra_text == "@e");
    assert(!pmgr.players[s_idx].alive && !pmgr.players[a_idx].alive);
    assert(command::flush_pending_kill_requests(mobs, ds) == 4); // 3 mobs (incl. dim1) + 1 xp orb
    assert(count_alive_mobs(mobs) == 0 && count_alive_orbs(ds) == 0);

    // 9. Malformed selector, extra args, and player-only selectors with type=!player fail cleanly
    pmgr.players[s_idx].alive = true;
    pmgr.players[s_idx].health = 20.0;
    pmgr.players[a_idx].alive = true;
    pmgr.players[a_idx].health = 20.0;
    let r_s_not = command::dispatch("Steve", false, "/kill @s[type=!minecraft:player]", w, pmgr, perms);
    assert(!r_s_not.ok && r_s_not.action == command::CommandActionKind.None);
    let r_a_not = command::dispatch("Steve", false, "/kill @a[type=!minecraft:player]", w, pmgr, perms);
    assert(!r_a_not.ok && r_a_not.action == command::CommandActionKind.None);
    let r_bad = command::dispatch("Steve", false, "/kill @e[badkey=1]", w, pmgr, perms);
    assert(!r_bad.ok && contains_substr(r_bad.output, "Invalid entity selector"));
    let r_extra = command::dispatch("Steve", false, "/kill Steve extra", w, pmgr, perms);
    assert(!r_extra.ok);
    assert(!command::has_pending_kill_requests());

    // 10. Synchronous dispatch_kill_with_entities: @n cross-pool nearest tie-breaking & zero-match
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:zombie", 3.0, 64.0, 0.0, 0);
    let _ = mob::spawn_by_name_dim(mobs, "minecraft:cow", 12.0, 64.0, 0.0, 0);
    var res_n1 = command::CommandResult {};
    let _ = command::dispatch_kill_with_entities("Steve", false, "@n[x=4,y=64,z=0]", pmgr, mobs, ds, perms, res_n1);
    assert(res_n1.ok && res_n1.arg_i32 == 1 && res_n1.target_name == "zombie");
    assert(res_n1.i18n_key == "commands.kill.success.single");
    assert(pmgr.players[s_idx].alive && pmgr.players[a_idx].alive && count_alive_mobs(mobs) == 1);

    var res_n2 = command::CommandResult {};
    let _ = command::dispatch_kill_with_entities("Steve", false, "@n[x=7.5,y=64,z=0]", pmgr, mobs, ds, perms, res_n2);
    assert(res_n2.ok && res_n2.arg_i32 == 1 && res_n2.target_name == "Alex");
    assert(!pmgr.players[a_idx].alive && pmgr.players[s_idx].alive && count_alive_mobs(mobs) == 1);

    var res_none = command::CommandResult {};
    let _ = command::dispatch_kill_with_entities("Steve", false, "@e[type=creeper]", pmgr, mobs, ds, perms, res_none);
    assert(!res_none.ok && res_none.action == command::CommandActionKind.None);

    command::clear_pending_kill_requests();
}

fn test_w14_07_data_command_parity() {
    command::reset_world_cmd_state();
    var w = world::World { seed: 1407 };
    world::init(w, config::WorldConfig { world_type: "superflat" }, 1407);
    var pmgr = player::Manager {};
    let s_idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 10.5, 64.0, -3.25, 0);
    let a_idx = player::spawn_player(pmgr, "Alex", version::Edition.Bedrock, 20.0, 70.0, 5.0, 0);
    let _ = player::spawn_player(pmgr, "Guest", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    pmgr.players[a_idx].dim = world::DIM_NETHER;
    var perms = permission::Engine {};
    permission::set_op_level(perms, "Steve", permission::OP_LEVEL_GAMEMASTER);
    permission::set_op_level(perms, "Alex", permission::OP_LEVEL_GAMEMASTER);

    // 1. Permission gate (op level 2 required)
    let r_deny = command::dispatch("Guest", false, "/data get storage lw:s", w, pmgr, perms);
    assert(!r_deny.ok);

    // 2. Storage legacy key/value behavior + empty storage compound
    let r_empty = command::dispatch("Steve", false, "/data get storage lw:empty", w, pmgr, perms);
    assert(r_empty.ok && r_empty.extra_text == "{}" && r_empty.arg_i32 == 0);
    assert(command::dispatch("Steve", false, "/data merge storage lw:s counter 42", w, pmgr, perms).ok);
    let r_leg = command::dispatch("Steve", false, "/data get storage lw:s counter", w, pmgr, perms);
    assert(r_leg.ok && r_leg.extra_text == "42" && r_leg.arg_i32 == 42);
    assert(contains_substr(r_leg.output, "Storage lw:s counter = 42"));
    let r_rem = command::dispatch("Steve", false, "/data remove storage lw:s counter", w, pmgr, perms);
    assert(r_rem.ok && r_rem.output == "Removed storage data");
    assert(!command::dispatch("Steve", false, "/data get storage lw:s counter", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data remove storage lw:s counter", w, pmgr, perms).ok);

    // 3. Storage single-token SNBT compound merge, full get, scaled get, and invalid SNBT
    assert(command::dispatch("Steve", false, "/data merge storage lw:s {a:10,b:\"hi\",c:2.5d}", w, pmgr, perms).ok);
    let r_all_s = command::dispatch("Steve", false, "/data get storage lw:s", w, pmgr, perms);
    assert(r_all_s.ok && r_all_s.arg_i32 == 3);
    assert(contains_substr(r_all_s.extra_text, "a:10") && contains_substr(r_all_s.extra_text, "b:\"hi\"") && contains_substr(r_all_s.extra_text, "c:2.5d"));
    let r_sc1 = command::dispatch("Steve", false, "/data get storage lw:s a 2", w, pmgr, perms);
    assert(r_sc1.ok && r_sc1.extra_text == "20" && r_sc1.arg_i32 == 20 && abs(r_sc1.fx - 20.0) < 0.001);
    let r_sc2 = command::dispatch("Steve", false, "/data get storage lw:s a 0.25", w, pmgr, perms);
    assert(r_sc2.ok && r_sc2.arg_i32 == 2 && abs(r_sc2.fx - 2.5) < 0.001);
    let r_sc_d = command::dispatch("Steve", false, "/data get storage lw:s c 4", w, pmgr, perms);
    assert(r_sc_d.ok && r_sc_d.extra_text == "10" && r_sc_d.arg_i32 == 10);
    assert(!command::dispatch("Steve", false, "/data get storage lw:s b 2", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data get storage lw:s a abc", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data merge storage lw:s {bad", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data merge storage lw:s {}", w, pmgr, perms).ok);

    // 4. Storage modify: set, append, prepend, merge, from storage/block/entity, overflow guard
    assert(command::dispatch("Steve", false, "/data modify storage lw:s dst set value keep", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data modify storage lw:s dst set from storage lw:s missing", w, pmgr, perms).ok);
    let r_keep = command::dispatch("Steve", false, "/data get storage lw:s dst", w, pmgr, perms);
    assert(r_keep.ok && r_keep.extra_text == "keep");

    assert(command::dispatch("Steve", false, "/data modify storage lw:s lst append value 1", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data modify storage lw:s lst append value 2", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data modify storage lw:s lst prepend value 0", w, pmgr, perms).ok);
    let r_lst = command::dispatch("Steve", false, "/data get storage lw:s lst", w, pmgr, perms);
    assert(r_lst.ok && r_lst.extra_text == "[0,1,2]");
    assert(!command::dispatch("Steve", false, "/data modify storage lw:s a append value 9", w, pmgr, perms).ok);

    assert(command::dispatch("Steve", false, "/data modify storage lw:s obj merge value {x:1}", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data modify storage lw:s obj merge value {x:9,y:2}", w, pmgr, perms).ok);
    let r_obj = command::dispatch("Steve", false, "/data get storage lw:s obj", w, pmgr, perms);
    assert(r_obj.ok && r_obj.extra_text == "{x:9,y:2}");
    assert(!command::dispatch("Steve", false, "/data modify storage lw:s a merge value {x:1}", w, pmgr, perms).ok);

    assert(command::dispatch("Steve", false, "/data modify storage lw:s iarr set value [I;1,2]", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data modify storage lw:s iarr append value 3", w, pmgr, perms).ok);
    let r_iarr = command::dispatch("Steve", false, "/data get storage lw:s iarr", w, pmgr, perms);
    assert(r_iarr.ok && r_iarr.extra_text == "[I;1,2,3]");

    assert(command::dispatch("Steve", false, "/data modify storage lw:dst copied set from storage lw:s a", w, pmgr, perms).ok);
    let r_cp = command::dispatch("Steve", false, "/data get storage lw:dst copied", w, pmgr, perms);
    assert(r_cp.ok && r_cp.extra_text == "10");

    let r_big0 = command::dispatch("Steve", false, "/data modify storage lw:s big set value [aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa]", w, pmgr, perms);
    assert(r_big0.ok);
    let r_big_ov = command::dispatch("Steve", false, "/data modify storage lw:s big append value bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", w, pmgr, perms);
    assert(!r_big_ov.ok && contains_substr(r_big_ov.output, "128"));
    let r_big_chk = command::dispatch("Steve", false, "/data get storage lw:s big", w, pmgr, perms);
    assert(r_big_chk.ok && r_big_chk.extra_text == "[aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa]");

    // 5. Block data: live id/coords, relative ~ ~ ~, merge SNBT & key/val, read-only guards, modify, remove, OOB
    let r_sb = command::dispatch("Steve", false, "/setblock 10 64 -4 minecraft:chest", w, pmgr, perms);
    assert(r_sb.ok);
    let r_bg_rel = command::dispatch("Steve", false, "/data get block ~ ~ ~", w, pmgr, perms);
    assert(r_bg_rel.ok && r_bg_rel.arg_i32 == 4 && r_bg_rel.x1 == 10 && r_bg_rel.y1 == 64 && r_bg_rel.z1 == -4);
    assert(contains_substr(r_bg_rel.extra_text, "id:\"minecraft:chest\""));
    assert(contains_substr(r_bg_rel.extra_text, "x:10,y:64,z:-4"));
    let r_bid = command::dispatch("Steve", false, "/data get block 10 64 -4 id", w, pmgr, perms);
    assert(r_bid.ok && r_bid.extra_text == "\"minecraft:chest\"");
    let r_by = command::dispatch("Steve", false, "/data get block 10 64 -4 y 2", w, pmgr, perms);
    assert(r_by.ok && r_by.extra_text == "128" && r_by.arg_i32 == 128);

    assert(command::dispatch("Steve", false, "/data merge block 10 64 -4 {Lock:\"secret\",power:7}", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data merge block 10 64 -4 note hi", w, pmgr, perms).ok);
    let r_ball = command::dispatch("Steve", false, "/data get block 10 64 -4", w, pmgr, perms);
    assert(r_ball.ok && r_ball.arg_i32 == 7);
    assert(contains_substr(r_ball.output, "Lock:\"secret\"") && contains_substr(r_ball.output, "power:7") && contains_substr(r_ball.output, "note:hi"));

    // Read-only block metadata fields (id/x/y/z) rejected on direct write, skipped when mixed in compound merge
    assert(!command::dispatch("Steve", false, "/data merge block 10 64 -4 id minecraft:stone", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data merge block 10 64 -4 {id:\"minecraft:stone\",x:0}", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data modify block 10 64 -4 y set value 1", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data merge block 10 64 -4 {id:\"minecraft:stone\",tag:5}", w, pmgr, perms).ok);
    let r_bid2 = command::dispatch("Steve", false, "/data get block 10 64 -4 id", w, pmgr, perms);
    assert(r_bid2.ok && r_bid2.extra_text == "\"minecraft:chest\"");
    let r_btag = command::dispatch("Steve", false, "/data get block 10 64 -4 tag", w, pmgr, perms);
    assert(r_btag.ok && r_btag.extra_text == "5");

    assert(command::dispatch("Steve", false, "/data modify block 10 64 -4 items append value 1", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data modify block 10 64 -4 items prepend value 0", w, pmgr, perms).ok);
    let r_bitems = command::dispatch("Steve", false, "/data get block 10 64 -4 items", w, pmgr, perms);
    assert(r_bitems.ok && r_bitems.extra_text == "[0,1]");
    assert(command::dispatch("Steve", false, "/data modify block 10 64 -4 from_s set from storage lw:s a", w, pmgr, perms).ok);
    let r_bfroms = command::dispatch("Steve", false, "/data get block 10 64 -4 from_s", w, pmgr, perms);
    assert(r_bfroms.ok && r_bfroms.extra_text == "10");
    assert(command::dispatch("Steve", false, "/data modify block 10 64 -4 meta merge value {k:1}", w, pmgr, perms).ok);
    let r_bmeta = command::dispatch("Steve", false, "/data get block 10 64 -4 meta", w, pmgr, perms);
    assert(r_bmeta.ok && r_bmeta.extra_text == "{k:1}");
    assert(command::dispatch("Steve", false, "/data modify storage lw:s blk_pow set from block 10 64 -4 power", w, pmgr, perms).ok);
    let r_bpow = command::dispatch("Steve", false, "/data get storage lw:s blk_pow", w, pmgr, perms);
    assert(r_bpow.ok && r_bpow.extra_text == "7");

    assert(command::dispatch("Steve", false, "/data remove block 10 64 -4 note", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data remove block 10 64 -4 note", w, pmgr, perms).ok);

    // World bounds checks (Overworld -64..319, Nether 0..127, horizontal limit)
    let r_ow_lo = command::dispatch("Steve", false, "/data get block 0 -65 0", w, pmgr, perms);
    assert(!r_ow_lo.ok && contains_substr(r_ow_lo.output, "out of this world"));
    let r_ow_hi = command::dispatch("Steve", false, "/data get block 0 320 0", w, pmgr, perms);
    assert(!r_ow_hi.ok && contains_substr(r_ow_hi.output, "out of this world"));
    let r_ne_lo = command::dispatch("Alex", false, "/data get block 0 -1 0", w, pmgr, perms);
    assert(!r_ne_lo.ok && contains_substr(r_ne_lo.output, "out of this world"));
    let r_ne_hi = command::dispatch("Alex", false, "/data get block 0 128 0", w, pmgr, perms);
    assert(!r_ne_hi.ok && contains_substr(r_ne_hi.output, "out of this world"));
    assert(!command::dispatch("Steve", false, "/data get block 30000000 64 0", w, pmgr, perms).ok);

    // 6. Entity data: read-only live Vanilla player fields + mutation rejection
    pmgr.players[s_idx].health = 15.5;
    pmgr.players[s_idx].hunger_state.food = 14;
    pmgr.players[s_idx].gamemode = 2;
    pmgr.players[s_idx].selected_slot = 4;
    pmgr.players[s_idx].xp_state.level = 19;
    pmgr.players[s_idx].air_supply = 180;
    pmgr.players[s_idx].fire_ticks = 40;
    pmgr.players[s_idx].on_ground = false;

    let r_ent_all = command::dispatch("Steve", false, "/data get entity @s", w, pmgr, perms);
    assert(r_ent_all.ok && r_ent_all.arg_i32 == 10 && r_ent_all.target_name == "Steve");
    assert(contains_substr(r_ent_all.output, "Pos:[") && contains_substr(r_ent_all.output, "Health:"));
    assert(contains_substr(r_ent_all.output, "foodLevel:14") && contains_substr(r_ent_all.output, "playerGameType:2"));
    assert(contains_substr(r_ent_all.output, "SelectedItemSlot:4") && contains_substr(r_ent_all.output, "XpLevel:19"));
    assert(contains_substr(r_ent_all.output, "Air:180s") && contains_substr(r_ent_all.output, "Fire:40s"));
    assert(contains_substr(r_ent_all.output, "OnGround:0b") && contains_substr(r_ent_all.output, "Dimension:\"minecraft:overworld\""));

    let r_eh = command::dispatch("Steve", false, "/data get entity @p Health 2", w, pmgr, perms);
    assert(r_eh.ok && r_eh.extra_text == "31" && r_eh.arg_i32 == 31 && abs(r_eh.fx - 31.0) < 0.001);
    let r_ep1 = command::dispatch("Steve", false, "/data get entity Steve Pos[1] 0.5", w, pmgr, perms);
    assert(r_ep1.ok && r_ep1.arg_i32 == 32 && abs(r_ep1.fx - 32.0) < 0.001);
    let r_epos = command::dispatch("Steve", false, "/data get entity @s Pos", w, pmgr, perms);
    assert(r_epos.ok && contains_substr(r_epos.extra_text, "[") && contains_substr(r_epos.extra_text, "d]"));
    let r_efood = command::dispatch("Steve", false, "/data get entity @s foodLevel", w, pmgr, perms);
    assert(r_efood.ok && r_efood.extra_text == "14");
    let r_egm = command::dispatch("Steve", false, "/data get entity @s playerGameType", w, pmgr, perms);
    assert(r_egm.ok && r_egm.extra_text == "2");
    let r_eslot = command::dispatch("Steve", false, "/data get entity @s SelectedItemSlot", w, pmgr, perms);
    assert(r_eslot.ok && r_eslot.extra_text == "4");
    let r_exp = command::dispatch("Steve", false, "/data get entity @s XpLevel", w, pmgr, perms);
    assert(r_exp.ok && r_exp.extra_text == "19");
    let r_eair = command::dispatch("Steve", false, "/data get entity @s Air", w, pmgr, perms);
    assert(r_eair.ok && r_eair.extra_text == "180s");
    let r_efire = command::dispatch("Steve", false, "/data get entity @s Fire", w, pmgr, perms);
    assert(r_efire.ok && r_efire.extra_text == "40s");
    let r_eog = command::dispatch("Steve", false, "/data get entity @s OnGround", w, pmgr, perms);
    assert(r_eog.ok && r_eog.extra_text == "0b");
    let r_edim = command::dispatch("Steve", false, "/data get entity @s Dimension", w, pmgr, perms);
    assert(r_edim.ok && r_edim.extra_text == "\"minecraft:overworld\"");
    let r_adim = command::dispatch("Steve", false, "/data get entity Alex Dimension", w, pmgr, perms);
    assert(r_adim.ok && r_adim.extra_text == "\"minecraft:the_nether\"");
    assert(!command::dispatch("Steve", false, "/data get entity @s Dimension 2", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data get entity @s UnknownTag", w, pmgr, perms).ok);

    assert(command::dispatch("Steve", false, "/data modify storage lw:s xp_copy set from entity @s XpLevel", w, pmgr, perms).ok);
    let r_xpc = command::dispatch("Steve", false, "/data get storage lw:s xp_copy", w, pmgr, perms);
    assert(r_xpc.ok && r_xpc.extra_text == "19");

    let r_ghost = command::dispatch("Steve", false, "/data get entity Ghost", w, pmgr, perms);
    assert(!r_ghost.ok && contains_substr(r_ghost.output, "No entity was found"));
    assert(!command::dispatch("Steve", false, "/data get entity @a", w, pmgr, perms).ok);

    let r_em = command::dispatch("Steve", false, "/data merge entity @s {Health:20f}", w, pmgr, perms);
    assert(!r_em.ok && contains_substr(r_em.output, "Cannot modify player data"));
    let r_er = command::dispatch("Steve", false, "/data remove entity @s Health", w, pmgr, perms);
    assert(!r_er.ok && contains_substr(r_er.output, "Cannot modify player data"));
    let r_emod = command::dispatch("Steve", false, "/data modify entity @s Health set value 20f", w, pmgr, perms);
    assert(!r_emod.ok && contains_substr(r_emod.output, "Cannot modify player data"));
    let r_em_ghost = command::dispatch("Steve", false, "/data merge entity Ghost {Health:20f}", w, pmgr, perms);
    assert(!r_em_ghost.ok && contains_substr(r_em_ghost.output, "No entity was found"));

    // 7. Bounded 256-entry cap & atomic compound overflow rejection (storage & block)
    command::reset_world_cmd_state();
    var cmd_buf: u8[>..] = [];
    for i in 255 {
        cmd_buf.clear();
        format(cmd_buf, "/data merge storage lw:cap k", i, " 1");
        assert(command::dispatch("Steve", false, cmd_buf, w, pmgr, perms).ok);
    }
    assert(!command::dispatch("Steve", false, "/data merge storage lw:cap {k255:1,k256:2}", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data get storage lw:cap k255", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data merge storage lw:cap k255 1", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data merge storage lw:cap k256 1", w, pmgr, perms).ok);

    for i in 255 {
        cmd_buf.clear();
        format(cmd_buf, "/data merge block 10 64 -4 b", i, " 1");
        assert(command::dispatch("Steve", false, cmd_buf, w, pmgr, perms).ok);
    }
    assert(!command::dispatch("Steve", false, "/data merge block 10 64 -4 {b255:1,b256:2}", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data get block 10 64 -4 b255", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/data merge block 10 64 -4 b255 1", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/data merge block 10 64 -4 b256 1", w, pmgr, perms).ok);

    command::reset_world_cmd_state();
}

fn test_w15_08_data_registry_usage() {
    let sp, ok_sp = command::find_spec("data");
    assert(ok_sp);
    assert(sp.name == "data" && sp.perm_node == "data" && sp.op_level == 2 && !sp.default_allowed);
    assert(contains_substr(sp.usage, "get"));
    assert(contains_substr(sp.usage, "merge"));
    assert(contains_substr(sp.usage, "modify"));
    assert(contains_substr(sp.usage, "remove"));
    assert(contains_substr(sp.usage, "block"));
    assert(contains_substr(sp.usage, "entity"));
    assert(contains_substr(sp.usage, "storage"));
    assert(contains_substr(sp.description, "block"));
    assert(contains_substr(sp.description, "entity"));
    assert(contains_substr(sp.description, "storage"));

    var help_out: u8[>..] = [];
    assert(command::format_help_detail("data", help_out));
    assert(contains_substr(help_out, "get") && contains_substr(help_out, "merge"));
    assert(contains_substr(help_out, "modify") && contains_substr(help_out, "remove"));
    assert(contains_substr(help_out, "block") && contains_substr(help_out, "entity") && contains_substr(help_out, "storage"));
}

fn run_all() {
    test_parser_coords_and_target_selectors();
    test_gamerules_vanilla_26_3();
    test_advancements_and_recipe_book();
    test_rbac_op_levels_0_to_4();
    test_core_vanilla_commands_dispatch();
    test_summon_zombie_id_and_centering();
    test_w18_t02_summon_all_vanilla_26_3_entities();
    test_tick_freeze_step_rate_and_packets();
    test_pl8_brigadier_parser();
    test_pl8_selectors_26_3();
    test_pl8_execute_subcommands();
    test_pl8_damage_command();
    test_pl9_remaining_26_3_commands();
    test_pl10_admin_and_permissions();
    test_w13b_14_vanilla_26_3_command_parity();
    test_w14_cmd_cap_unpublish_and_root_children_128();
    test_w13_p10_entity_cmd_parity();
    test_w18_t01_long_token_args();
    test_w19_s06_java_26_3_commands_parity();
    test_w13_10_kill_selector_parity();
    test_w14_07_data_command_parity();
    test_w15_08_data_registry_usage();
    print("[PASS] test_area11_commands");
}

fn main() {
    run_all();
}
