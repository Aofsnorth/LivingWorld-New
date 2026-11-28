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

    // Verify all 17 vanilla 26.3 gamerules and defaults
    assert(command::GAMERULE_COUNT == 17);
    assert(command::g_gamerules.do_daylight_cycle == true);
    assert(command::g_gamerules.do_weather_cycle == true);
    assert(command::g_gamerules.keep_inventory == false);
    assert(command::g_gamerules.mob_griefing == true);
    assert(command::g_gamerules.do_mob_spawning == true);
    assert(command::g_gamerules.do_fire_tick == true);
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
    assert(a3.ok && a3.arg_i32 == 5);
    assert(command::adv_has(command::g_advancements, "Alex", "end/elytra"));

    let a4 = command::dispatch("Steve", false, "/advancement revoke Alex everything", w, pmgr, perms);
    assert(a4.ok && command::adv_completed_count(command::g_advancements, "Alex") == 0);

    let a5 = command::dispatch("Steve", false, "/advancement grant @a only story/root", w, pmgr, perms);
    assert(a5.ok && command::adv_has(command::g_advancements, "Alex", "story/root"));

    let a_bad = command::dispatch("Steve", false, "/advancement grant Alex only minecraft:fake/adv", w, pmgr, perms);
    assert(!a_bad.ok);

    // /recipe give|take (single + wildcard across @a)
    let r1 = command::dispatch("Steve", false, "/recipe give Alex minecraft:straw_bed", w, pmgr, perms);
    assert(r1.ok && r1.arg_i32 == 1 && command::recipe_has(command::g_recipe_book, "Alex", "straw_bed"));

    let r2 = command::dispatch("Steve", false, "/recipe give @a *", w, pmgr, perms);
    assert(r2.ok && command::recipe_unlocked_count(command::g_recipe_book, "Steve") == 32);
    assert(command::recipe_unlocked_count(command::g_recipe_book, "Alex") == 32);

    let r3 = command::dispatch("Steve", false, "/recipe take Alex decorated_pot", w, pmgr, perms);
    assert(r3.ok && r3.arg_i32 == 1 && !command::recipe_has(command::g_recipe_book, "Alex", "minecraft:decorated_pot"));

    let r4 = command::dispatch("Steve", false, "/recipe take Alex *", w, pmgr, perms);
    assert(r4.ok && command::recipe_unlocked_count(command::g_recipe_book, "Alex") == 0);

    let r_bad = command::dispatch("Steve", false, "/recipe give Alex minecraft:nonexistent_recipe", w, pmgr, perms);
    assert(!r_bad.ok);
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

    // Registry backward compatibility + extended count
    assert(command::spec_count() == 23);
    assert(command::total_spec_count() == 31);
    let _, ok_gr = command::find_spec("gamerule");
    assert(ok_gr);
    let _, ok_adv = command::find_spec("advancement");
    assert(ok_adv);
    let _, ok_rec = command::find_spec("recipe");
    assert(ok_rec);
}

fn run_all() {
    test_parser_coords_and_target_selectors();
    test_gamerules_vanilla_26_3();
    test_advancements_and_recipe_book();
    test_rbac_op_levels_0_to_4();
    test_core_vanilla_commands_dispatch();
    print("[PASS] test_area11_commands");
}

fn main() {
    run_all();
}
