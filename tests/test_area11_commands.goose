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
    assert(r2.ok && command::recipe_unlocked_count(command::g_recipe_book, "Steve") == command::RECIPE_BOOK_COUNT as i32);
    assert(command::recipe_unlocked_count(command::g_recipe_book, "Alex") == command::RECIPE_BOOK_COUNT as i32);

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
    assert(command::total_spec_count() == 50);
    let _, ok_gr = command::find_spec("gamerule");
    assert(ok_gr);
    let _, ok_adv = command::find_spec("advancement");
    assert(ok_adv);
    let _, ok_rec = command::find_spec("recipe");
    assert(ok_rec);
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
    let r_enc = command::dispatch("Steve", false, "/enchant Steve protection 4", w, pmgr, perms);
    assert(r_enc.ok && pmgr.players[s_idx].protection_epf == 4);
    assert(!command::dispatch("Steve", false, "/enchant Steve protection 5", w, pmgr, perms).ok);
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

    // /playsound, /stopsound, /particle
    assert(command::dispatch("Steve", false, "/playsound minecraft:entity.experience_orb.pickup master @a 0 64 0 1.0 1.2", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/stopsound @a master", w, pmgr, perms).ok);
    assert(command::g_pl9_store.sound_events.len == 4);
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

fn run_all() {
    test_parser_coords_and_target_selectors();
    test_gamerules_vanilla_26_3();
    test_advancements_and_recipe_book();
    test_rbac_op_levels_0_to_4();
    test_core_vanilla_commands_dispatch();
    test_summon_zombie_id_and_centering();
    test_tick_freeze_step_rate_and_packets();
    test_pl9_remaining_26_3_commands();
    print("[PASS] test_area11_commands");
}

fn main() {
    run_all();
}
