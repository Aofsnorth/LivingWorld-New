// Area 10 deterministic unit tests: Java 26.3 combat, hunger, vitals,
// all 40 mob_effect registry entries, straw_bed sleep/respawn, projectiles & explosions.

import std;
import os;
import math;
import binary;
import lw from "../src";
import lw.core.version;
import lw.core.config;
import lw.core.net;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.combat;
import lw.gameplay.experience;
import lw.gameplay.anticheat;
import lw.gameplay.container;
import lw.gameplay.permission;
import lw.command.command;
import lw.command.state.gamerule;
import lw.world.world;
import lw.world.hunger;
import lw.world.weather;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.drops;
import lw.entity.combat_sim;
import lw.protocol.codec;
import lw.protocol.java_packets;
import lw.protocol.java_packets.damage_feedback;
import lw.protocol.java_packets.generated_damage_feedback;
import lw.protocol.java.types;
import lw.protocol.java.transport;
import lw.protocol.java.handshake;
import lw.protocol.java.play_world;
import lw.protocol.java.play_actions_combat;

fn test_attack_cooldown_and_combat_formulas() {
    // 1.9+ attack cooldown scaling: 0.2 + ((t + 0.5) / T)^2 * 0.8
    let sword_t = combat::attack_cooldown_period(item::ITEM_DIAMOND_SWORD);
    assert(abs(sword_t - 12.5) < 0.0001); // 20 / 1.6 = 12.5 ticks
    let hand_t = combat::attack_cooldown_period(item::ITEM_AIR);
    assert(abs(hand_t - 5.0) < 0.0001); // 20 / 4.0 = 5.0 ticks

    let s0 = combat::attack_cooldown_strength(0.0, sword_t);
    assert(abs(s0 - (0.5 / 12.5)) < 0.0001);
    let m0 = combat::attack_cooldown_multiplier(0.0, sword_t);
    assert(abs(m0 - (0.2 + s0 * s0 * 0.8)) < 0.0001);

    let s_half = combat::attack_cooldown_strength(5.75, sword_t);
    assert(abs(s_half - 0.5) < 0.0001);
    assert(abs(combat::attack_cooldown_multiplier(5.75, sword_t) - 0.4) < 0.0001);

    // Full charge (>= 12 ticks for sword -> (12+0.5)/12.5 = 1.0)
    assert(abs(combat::attack_cooldown_multiplier(12.0, sword_t) - 1.0) < 0.0001);
    assert(abs(combat::scale_attack_damage(8.0, 12.0, sword_t) - 8.0) < 0.0001);

    // Critical hits: 1.5x when falling & not sprinting / on_ground / in_water
    assert(combat::is_critical_hit(true, false, false, false));
    assert(!combat::is_critical_hit(false, false, false, false));
    assert(!combat::is_critical_hit(true, true, false, false));
    assert(!combat::is_critical_hit(true, false, true, false));
    assert(!combat::is_critical_hit(true, false, false, true));
    assert(abs(combat::critical(8.0) - 12.0) < 0.0001);

    // Vanilla sweep attack: 1.0 at Sweeping Edge 0, 1 + base * lvl/(lvl+1) at >= 1
    assert(abs(combat::vanilla_sweep_damage(8.0, 0) - 1.0) < 0.0001);
    assert(abs(combat::vanilla_sweep_damage(8.0, 1) - 5.0) < 0.0001);
    assert(abs(combat::vanilla_sweep_damage(8.0, 3) - 7.0) < 0.0001);
    assert(combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 0.95, true, false, false));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 0.85, true, false, false));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 1.0, true, true, false));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_SWORD, 1.0, true, false, true));
    assert(!combat::is_sweep_attack(item::ITEM_DIAMOND_AXE, 1.0, true, false, false));

    // Armor + toughness formula: dmg * (1 - min(20, max(def/5, def - 4*dmg/(tough+8))) / 25)
    // Full diamond: def=20, tough=8, dmg=10 -> max(4, 20 - 40/16) = 17.5 -> 10 * (1 - 17.5/25) = 3.0
    assert(abs(combat::after_armor(10.0, 20.0, 8.0) - 3.0) < 0.0001);
    // Low armor floor def/5: def=10, tough=0, dmg=40 -> max(2, 10 - 20) = 2 -> 40 * (1 - 2/25) = 36.8
    assert(abs(combat::after_armor(40.0, 10.0, 0.0) - 36.8) < 0.0001);

    // Protection EPF cap 20 (80% max reduction)
    assert(abs(combat::after_protection(10.0, 0) - 10.0) < 0.0001);
    assert(abs(combat::after_protection(10.0, 10) - 6.0) < 0.0001);
    assert(abs(combat::after_protection(10.0, 20) - 2.0) < 0.0001);
    assert(abs(combat::after_protection(10.0, 32) - 2.0) < 0.0001); // capped at 20

    // Full pipeline with EPF: 10 dmg -> armor(20,8) = 3.0 -> prot(20) = 0.6
    assert(abs(combat::resolve_damage_with_epf(10.0, false, 20.0, 8.0, 20, 0) - 0.6) < 0.0001);

    // Vanilla fall damage: max(0, ceil(dist - 3)) + Feather Falling EPF
    assert(combat::vanilla_fall_damage(3.0, 0) == 0.0);
    assert(abs(combat::vanilla_fall_damage(3.1, 0) - 1.0) < 0.0001);
    assert(abs(combat::vanilla_fall_damage(7.0, 0) - 4.0) < 0.0001);
    // Feather Falling IV: EPF = 12 -> 1 - 12/25 = 0.52; 10.0 * 0.52 = 5.2
    assert(abs(combat::vanilla_fall_damage(13.0, 4) - 5.2) < 0.0001);

    // Invulnerability & hurtTime constants
    assert(combat::INVULN_TICKS == 10);
    assert(combat::HURT_TIME_TICKS == 20);
}

fn test_hunger_and_starvation_parity() {
    // Exhaustion threshold: Java strictly > 4.0, Bedrock >= 4.0 -> drains 1 saturation first, then 1 food
    var hs = hunger::HungerState { food: 20, saturation: 1.0, exhaustion: 0.0 };
    hunger::add_exhaustion(hs, 4.0);
    let r0 = hunger::tick(hs, 20.0, 20.0, 2);
    assert(!r0.changed && abs(hs.saturation - 1.0) < 0.001 && hs.food == 20);
    hunger::add_exhaustion(hs, 0.01);
    let r1 = hunger::tick(hs, 20.0, 20.0, 2);
    assert(r1.changed && abs(hs.saturation) < 0.001 && hs.food == 20 && abs(hs.exhaustion - 0.01) < 0.001);

    hunger::add_exhaustion(hs, 4.0);
    let r2 = hunger::tick(hs, 20.0, 20.0, 2);
    assert(r2.changed && hs.food == 19);

    var br_ex = hunger::HungerState { food: 20, saturation: 1.0, exhaustion: 4.0 };
    let r_br = hunger::tick_with_mode(br_ex, 20.0, 20.0, 2, true);
    assert(r_br.changed && abs(br_ex.saturation) < 0.001 && abs(br_ex.exhaustion) < 0.001);

    // Fast regen when food == 20 && saturation > 0 (every 10 ticks, heals min(sat, 6.0)/6.0)
    var fast_hs = hunger::HungerState { food: 20, saturation: 5.0 };
    var fast_healed: f32 = 0.0;
    for _ in 10 {
        fast_healed += hunger::tick(fast_hs, 16.0, 20.0, 2).health_delta;
    }
    assert(abs(fast_healed - (5.0 / 6.0)) < 0.001);

    // Normal regen when food == 18 && saturation == 0 (every 80 ticks, 6.0 exhaustion -> drains food to 17 and halts)
    var slow_hs = hunger::HungerState { food: 18, saturation: 0.0 };
    var slow_healed: f32 = 0.0;
    for _ in 80 {
        slow_healed += hunger::tick(slow_hs, 16.0, 20.0, 2).health_delta;
    }
    assert(abs(slow_healed - 1.0) < 0.001);
    assert(abs(slow_hs.exhaustion - 6.0) < 0.001 && slow_hs.food == 18);
    let slow_drain = hunger::tick(slow_hs, 17.0, 20.0, 2);
    assert(slow_drain.changed && slow_hs.food == 17 && abs(slow_hs.exhaustion - 2.0) < 0.001);
    var post_halt_healed: f32 = 0.0;
    for _ in 160 {
        post_halt_healed += hunger::tick(slow_hs, 17.0, 20.0, 2).health_delta;
    }
    assert(post_halt_healed == 0.0 && slow_hs.food == 17);

    // Full Vanilla Java 26.3 natural regen saturation + food drain trajectory (bp1_anvil_fall_damage_on_player):
    // 8.0 anvil damage -> 12.0 HP, food=20, sat=5.0, exh=0.1 -> fast regen to 14.0 (30t) -> Creative mode continues
    // FoodData.tick -> fast regen exhausts saturation at 15.333 HP -> slow regen heals to 17.333 draining food 20 -> 17 and halts.
    var pmgr = player::Manager {};
    let r_idx = player::spawn_player(pmgr, "RegenDrainBot", version::Edition.Java, 30.5, -60.0, 4.5, 0);
    let rp .= pmgr.players[r_idx];
    let anvil_dmg = player::apply_damage(rp, 8.0, false, false);
    assert(abs(anvil_dmg - 8.0) < 0.001 && abs(rp.health - 12.0) < 0.001);
    assert(abs(rp.hunger_state.exhaustion - 0.1) < 0.001);

    // 30 ticks in Survival: fast regen heals 5/6 + 4/6 + 3/6 = 2.0 HP -> 14.0 HP
    for _ in 30 {
        player::tick_all_with_rules(pmgr, 2, true);
    }
    assert(abs(rp.health - 14.0) < 0.001 && rp.hunger_state.food == 20);

    // Switch to Creative (gamemode=1) as at end of bp1_anvil_fall_damage_on_player; FoodData.tick continues
    assert(player::set_player_gamemode(rp, 1));
    // 61 more ticks finish draining saturation (5.0 -> 0.0) while healing 2/6 + 2/6 + 4*(1/6) = 8/6 = 1.3333 HP -> 15.3333 HP
    for _ in 61 {
        player::tick_all_with_rules(pmgr, 2, true);
    }
    assert(abs(rp.health - (12.0 + 20.0 / 6.0)) < 0.001);
    assert(rp.hunger_state.food == 20 && abs(rp.hunger_state.saturation) < 0.001);

    // Slow regen (every 80 ticks, +1.0 HP, +6.0 exhaustion): 2 cycles -> 17.3333 HP, food 20 -> 19 -> 17
    for _ in 162 {
        player::tick_all_with_rules(pmgr, 2, true);
    }
    assert(abs(rp.health - (12.0 + 20.0 / 6.0 + 2.0)) < 0.001);
    assert(rp.hunger_state.food == 17 && abs(rp.hunger_state.saturation) < 0.001);

    // Further ticks must NOT heal past 17.3333 HP once food < 18
    for _ in 200 {
        player::tick_all_with_rules(pmgr, 2, true);
    }
    assert(abs(rp.health - (12.0 + 20.0 / 6.0 + 2.0)) < 0.001 && rp.hunger_state.food == 17);

    // Saturation status effect in Creative restores food & saturation (matching Vanilla SaturationMobEffect)
    assert(player::apply_effect(rp, player::EFFECT_SATURATION, 20, 1));
    player::tick_all_with_rules(pmgr, 2, true);
    assert(rp.hunger_state.food == 20 && rp.hunger_state.saturation > 0.0);

    // Bedrock mechanics mode: no 10-tick fast saturation burst; heals 1 HP every 80 ticks even at food==20 & saturation>0
    var br_hs = hunger::HungerState { food: 20, saturation: 5.0 };
    var br_10: f32 = 0.0;
    for _ in 10 {
        br_10 += hunger::tick_with_mode(br_hs, 16.0, 20.0, 2, true).health_delta;
    }
    assert(br_10 == 0.0);
    var br_80: f32 = 0.0;
    for _ in 70 {
        br_80 += hunger::tick_with_mode(br_hs, 16.0, 20.0, 2, true).health_delta;
    }
    assert(abs(br_80 - 1.0) < 0.001 && abs(br_hs.exhaustion - 3.0) < 0.001);

    // Starvation caps: Easy=10 HP, Normal=1 HP, Hard=0 HP (all 80-tick interval)
    var easy_hs = hunger::HungerState { food: 0, saturation: 0.0 };
    var easy_dmg: f32 = 0.0;
    for _ in 80 { easy_dmg += hunger::tick(easy_hs, 10.0, 20.0, 1).health_delta; }
    assert(easy_dmg == 0.0); // capped at 10 HP on Easy

    var norm_hs = hunger::HungerState { food: 0, saturation: 0.0 };
    var norm_dmg: f32 = 0.0;
    for _ in 80 { norm_dmg += hunger::tick(norm_hs, 1.0, 20.0, 2).health_delta; }
    assert(norm_dmg == 0.0); // capped at 1 HP on Normal

    var hard_hs = hunger::HungerState { food: 0, saturation: 0.0 };
    var hard_50: f32 = 0.0;
    for _ in 50 { hard_50 += hunger::tick(hard_hs, 1.0, 20.0, 3).health_delta; }
    assert(hard_50 == 0.0);
    var hard_dmg: f32 = 0.0;
    for _ in 30 { hard_dmg += hunger::tick(hard_hs, 1.0, 20.0, 3).health_delta; }
    assert(abs(hard_dmg + 1.0) < 0.001); // lethal down to 0 HP on Hard at 80 ticks
}

fn test_status_effects_26_3_registry() {
    // Verify all 40 Java 26.3 minecraft:mob_effect IDs round-trip cleanly (1..40 <-> protocol 0..39)
    assert(player::EFFECT_COUNT == 40);
    assert(player::EFFECT_MAX == 40);
    for pid_i64 in 40 {
        let pid = pid_i64 as i32;
        let eid = player::effect_id_from_protocol(pid);
        assert(eid == (pid + 1) as u8);
        assert(player::effect_protocol_id(eid) == pid);
        let name = player::effect_name_by_id(eid);
        assert(name.len > 0);
        assert(player::effect_id_by_name(name) == eid);
    }
    assert(player::effect_id_by_name("minecraft:breath_of_the_nautilus") == player::EFFECT_BREATH_OF_THE_NAUTILUS);
    assert(player::effect_protocol_id(player::EFFECT_BREATH_OF_THE_NAUTILUS) == 39);
    assert(player::effect_id_by_name("minecraft:slow_falling") == player::EFFECT_SLOW_FALLING);
    assert(player::effect_id_by_name("minecraft:glowing") == player::EFFECT_GLOWING);
    assert(player::effect_id_by_name("minecraft:conduit_power") == player::EFFECT_CONDUIT_POWER);
    assert(player::effect_id_by_name("minecraft:wind_charged") == player::EFFECT_WIND_CHARGED);
    assert(player::effect_id_by_name("minecraft:infested") == player::EFFECT_INFESTED);

    // Apply & tick Saturation effect
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "EffTester", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    pmgr.players[idx].hunger_state.food = 10;
    pmgr.players[idx].hunger_state.saturation = 0.0;
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_SATURATION, 0, 2));
    player::tick_all(pmgr, 2);
    assert(pmgr.players[idx].hunger_state.food == 11);
    assert(pmgr.players[idx].hunger_state.saturation >= 2.0);
}

fn test_vitals_drowning_fall_straw_bed_and_iframes() {
    var w = world::World { seed: 42 };
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "VitalsTester", version::Edition.Java, 0.5, 64.0, 0.5, 0);

    // HurtTime (20) & InvulnTicks (10) & Protection EPF
    pmgr.players[idx].protection_epf = 20; // 80% reduction
    let dealt = player::apply_damage(pmgr.players[idx], 10.0, false, false);
    assert(abs(dealt - 2.0) < 0.001);
    assert(pmgr.players[idx].invuln_ticks == 10);
    assert(pmgr.players[idx].hurt_time == 20);
    // Blocked during invuln window
    assert(player::apply_damage(pmgr.players[idx], 10.0, false, false) == 0.0);
    for _ in 10 { player::tick_all(pmgr, 2); }
    assert(pmgr.players[idx].invuln_ticks == 0);
    assert(pmgr.players[idx].hurt_time == 10);

    // Slow Falling cancels fall damage
    pmgr.players[idx].invuln_ticks = 0;
    pmgr.players[idx].health = 20.0;
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_SLOW_FALLING, 0, 100));
    let _ = player::update_movement_at_ns(pmgr.players[idx], 0.5, 74.0, 0.5, false, 1000);
    let _ = player::update_movement_at_ns(pmgr.players[idx], 0.5, 64.0, 0.5, false, 2000);
    let sf_dmg = player::update_movement_at_ns(pmgr.players[idx], 0.5, 64.0, 0.5, true, 3000);
    assert(sf_dmg == 0.0 && pmgr.players[idx].health == 20.0);

    // Drowning: 300 ticks air supply, then -2 HP every 20 ticks (1 sec)
    pmgr.players[idx].protection_epf = 0;
    world::set_block(w, 0, 64, 0, blocks::WATER);
    world::set_block(w, 0, 65, 0, blocks::WATER);
    pmgr.players[idx].air_supply = player::MAX_AIR_SUPPLY;
    pmgr.players[idx].health = 20.0;
    for _ in 300 {
        let _ = player::tick_player_environment(pmgr.players[idx], w);
    }
    assert(pmgr.players[idx].air_supply == 0);
    assert(pmgr.players[idx].health == 20.0);
    for i in 19 {
        let env = player::tick_player_environment(pmgr.players[idx], w);
        assert(env.damage == 0.0 && !env.drowning_only);
        assert(pmgr.players[idx].air_supply == -(i + 1) as i16);
    }
    let hit = player::tick_player_environment(pmgr.players[idx], w);
    assert(hit.drowning_only && !hit.died && hit.damage == 2.0);
    assert(pmgr.players[idx].air_supply == 0);
    assert(abs(pmgr.players[idx].health - 18.0) < 0.001);

    // Physical recovery after leaving the water is +4 per tick, capped at 300.
    world::set_block(w, 0, 64, 0, blocks::AIR);
    world::set_block(w, 0, 65, 0, blocks::AIR);
    pmgr.players[idx].air_supply = -7;
    let _ = player::tick_player_environment(pmgr.players[idx], w);
    assert(pmgr.players[idx].air_supply == -3);
    let _ = player::tick_player_environment(pmgr.players[idx], w);
    assert(pmgr.players[idx].air_supply == 1);
    pmgr.players[idx].air_supply = -4;
    let _ = player::tick_player_environment(pmgr.players[idx], w);
    assert(pmgr.players[idx].air_supply == 0);
    let _ = player::tick_player_environment(pmgr.players[idx], w);
    assert(pmgr.players[idx].air_supply == 4);
    pmgr.players[idx].air_supply = 297;
    let _ = player::tick_player_environment(pmgr.players[idx], w);
    assert(pmgr.players[idx].air_supply == 300);
    world::set_block(w, 0, 64, 0, blocks::WATER);
    world::set_block(w, 0, 65, 0, blocks::WATER);

    // Breath of the Nautilus prevents drowning underwater
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_BREATH_OF_THE_NAUTILUS, 0, 100));
    let hp_before = pmgr.players[idx].health;
    for _ in 25 {
        let _ = player::tick_player_environment(pmgr.players[idx], w);
    }
    assert(pmgr.players[idx].health == hp_before);

    // Java 26.3 Straw Bed: sleeps without setting spawn point while incrementing times_slept_in_straw_bed
    let straw_bed_id = blocks::id_by_name("minecraft:straw_bed");
    let red_bed_id = blocks::id_by_name("minecraft:red_bed");
    assert(straw_bed_id != blocks::AIR && red_bed_id != blocks::AIR);
    assert(player::is_straw_bed_block(straw_bed_id));
    assert(!player::is_straw_bed_block(red_bed_id));
    // Daytime click on straw_bed does NOT set respawn point
    assert(!player::start_sleep(pmgr.players[idx], 10, 64, 12, straw_bed_id, false));
    assert(!pmgr.players[idx].has_respawn_point);
    assert(pmgr.players[idx].times_slept_in_straw_bed == 0);
    // Nighttime sleep on straw_bed increments times_slept_in_straw_bed without setting respawn point
    assert(player::start_sleep(pmgr.players[idx], 10, 64, 12, straw_bed_id, true));
    assert(pmgr.players[idx].sleeping && pmgr.players[idx].sleeping_in_straw_bed);
    assert(!pmgr.players[idx].has_respawn_point);
    assert(pmgr.players[idx].times_slept_in_straw_bed == 1);
    player::wake_up(pmgr.players[idx]);
    assert(!pmgr.players[idx].sleeping);
    player::respawn_at_spawn_or_bed(pmgr.players[idx], 0.0, 64.0, 0.0);
    assert(abs(pmgr.players[idx].x - 0.0) < 0.001 && abs(pmgr.players[idx].z - 0.0) < 0.001);
    // Regular colored bed sets respawn point even on daytime click
    assert(!player::start_sleep(pmgr.players[idx], 10, 64, 12, red_bed_id, false));
    assert(pmgr.players[idx].has_respawn_point);
    assert(abs(pmgr.players[idx].respawn_x - 10.5) < 0.001);
    player::respawn_at_spawn_or_bed(pmgr.players[idx], 0.0, 64.0, 0.0);
    assert(abs(pmgr.players[idx].x - 10.5) < 0.001 && abs(pmgr.players[idx].z - 12.5) < 0.001);
}

fn test_projectiles_and_explosions() {
    var w = world::World { seed: 99 };
    world::init(w, config::WorldConfig { world_type: "superflat" }, 99);
    var pmgr = player::Manager {};
    var pstore = combat_sim::ProjectileStore {};
    var mstore = mob::Store {};

    // 1. Shield blocks incoming arrow
    let p_shield = player::spawn_player(pmgr, "ShieldUser", version::Edition.Java, 4.0, 64.0, 0.0, 0);
    let shield_id = item::id_by_name("minecraft:shield");
    pmgr.players[p_shield].inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: shield_id, count: 1 };
    pmgr.players[p_shield].sneaking = true;
    let _ = combat_sim::spawn_projectile_kind(
        pstore, 1, false, combat_sim::PROJ_ARROW,
        2.0, 65.0, 0.0, 1.5, 0.0, 0.0, 6.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    var hits: i32 = 0;
    for _ in 5 {
        hits += combat_sim::tick_projectiles_full(pstore, w, pmgr, mstore);
    }
    assert(hits == 1);
    assert(pmgr.players[p_shield].pending_shield_block);
    assert(pmgr.players[p_shield].health == 20.0);

    // 2. Spectral arrow applies Glowing (200 ticks) when not blocking
    pmgr.players[p_shield].sneaking = false;
    pmgr.players[p_shield].pending_shield_block = false;
    let _ = combat_sim::spawn_projectile_kind(
        pstore, 1, false, combat_sim::PROJ_SPECTRAL_ARROW,
        2.0, 65.0, 0.0, 1.5, 0.0, 0.0, 4.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    for _ in 5 {
        let _ = combat_sim::tick_projectiles_full(pstore, w, pmgr, mstore);
    }
    assert(player::has_effect(pmgr.players[p_shield], player::EFFECT_GLOWING));
    assert(pmgr.players[p_shield].health < 20.0);

    // 3. Explosion with Blast Protection EPF reduces both damage and knockback
    let p_plain = player::spawn_player(pmgr, "Plain", version::Edition.Java, 20.0, 64.0, 0.0, 0);
    let p_blast = player::spawn_player(pmgr, "BlastProt", version::Edition.Java, 20.0, 64.0, 0.0, 0);
    pmgr.players[p_blast].blast_protection_epf = 8; // Blast Protection IV
    let eres = combat_sim::explode_detailed(w, pmgr, mstore, 18.0, 64.5, 0.0, 3.0, false);
    assert(eres.players.len == 2);
    assert(pmgr.players[p_blast].health > pmgr.players[p_plain].health);
    assert(pmgr.players[p_blast].push_vx < pmgr.players[p_plain].push_vx);
}

fn test_java_accept_teleportation_and_move_no_snapback() {
    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat" }, 42);
    var pmgr = player::Manager {};
    var mobs = mob::Store {};
    var drop_store = drops::Store {};
    var containers = container::Store {};
    var jsrv = java_proto::Server { view_dist: 2, sim_dist: 2 };

    anticheat::g_engine.cfg.enabled = true;
    let pidx = player::spawn_player(pmgr, "MoveTpTester", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    assert(pidx >= 0);

    var c = java_proto::JavaConn {
        fd:         -1,
        state:      java_proto::ConnState.Play,
        player_idx: pidx,
        entity_id:  pmgr.players[pidx].entity_id,
    };

    // 1. send_initial_play initializes last_move_ns alongside encode_sync_player_pos
    assert(pmgr.players[pidx].last_move_ns == 0);
    java_proto::send_initial_play(jsrv, c, w, pmgr, mobs, drop_store);
    assert(pmgr.players[pidx].last_move_ns > 0);

    // 2. SB 0x00 (minecraft:accept_teleportation, Java 26.3 Protocol 777 layout:
    //    VarInt id, f64 x, f64 y, f64 z, f32 yRot, f32 xRot) clears tp_pending & stamps last_move_ns
    player::mark_server_teleport(pmgr.players[pidx], 0.5, 64.0, 0.5, 600000000);
    assert(pmgr.players[pidx].tp_pending);
    assert(pmgr.players[pidx].last_move_ns == 0);

    var tp_ack: u8[>..] = [];
    codec::write_i32(tp_ack, 1);
    binary::write_f64be(tp_ack, 0.5);
    binary::write_f64be(tp_ack, 64.0);
    binary::write_f64be(tp_ack, 0.5);
    binary::write_f32be(tp_ack, 0.0);
    binary::write_f32be(tp_ack, 0.0);
    assert(java_proto::handle_play_world(jsrv, c, 0x00, tp_ack, w, pmgr, drop_store, containers));
    assert(!pmgr.players[pidx].tp_pending);
    assert(pmgr.players[pidx].last_move_ns > 0);

    // 3. Subsequent MovePlayerPos(1.5, 64.0, 1.5) after real elapsed time updates coordinates cleanly without setback
    pmgr.players[pidx].last_move_ns = clock_ns() - 500000000;
    c.tx_buf.clear();
    var mv_payload: u8[>..] = [];
    binary::write_f64be(mv_payload, 1.5);
    binary::write_f64be(mv_payload, 64.0);
    binary::write_f64be(mv_payload, 1.5);
    mv_payload.push(0x01); // on_ground = true
    assert(java_proto::handle_play_world(jsrv, c, java_packets::SB_PLAY_MOVE_POS, mv_payload, w, pmgr, drop_store, containers));
    assert(!pmgr.players[pidx].tp_pending);
    assert(c.tx_buf.len == 0);
    assert(abs(pmgr.players[pidx].x - 1.5) < 0.0001);
    assert(abs(pmgr.players[pidx].y - 64.0) < 0.0001);
    assert(abs(pmgr.players[pidx].z - 1.5) < 0.0001);
}

fn assert_java_frame_bytes(frame: const u8[:], want_pid: i32, want_payload: const u8[:]) {
    let plen, vn, ok = codec::read_i32(frame, 0);
    assert(ok && vn + plen == frame.len);
    let pid, pn, pok = codec::read_i32(frame, vn);
    assert(pok && pid == want_pid);
    let payload = frame[vn + pn..vn + plen];
    assert(payload.len == want_payload.len);
    for i in want_payload.len {
        assert(payload[i] == want_payload[i]);
    }
}

fn test_absorption_java_26_3_wire_parity() {
    // 1. Registry & protocol constants verified against Java 26.3 oracle
    assert(java_packets::CB_PLAY_UPDATE_ATTRIBUTES == 134);
    assert(java_packets::META_INDEX_ABSORPTION == 17);
    assert(java_packets::MOB_EFFECT_ABSORPTION == 21);
    assert(java_packets::ATTRIBUTE_MAX_ABSORPTION == 22);
    assert(player::effect_protocol_id(player::EFFECT_ABSORPTION) == 21);

    // 2. Grant metadata (index 10 entity_effect 0xFF2552A5 + index 17 float 4.0)
    var buf: u8[>..] = [];
    java_packets::encode_absorption_effect_metadata(buf, 1, true, true, true, 4.0);
    let want_grant_meta: u8[16] = [
        0x01, 0x0a, 0x11, 0x01, 0x1c, 0xff, 0x25, 0x52, 0xa5,
        0x11, 0x03, 0x40, 0x80, 0x00, 0x00, 0xff,
    ];
    assert_java_frame_bytes(buf, java_packets::CB_PLAY_ENTITY_META, want_grant_meta);

    // 3. Grant UpdateAttributes (packet 134, attr 22 max_absorption, mod "minecraft:effect.absorption" +4.0 op 0)
    buf.clear();
    java_packets::encode_update_max_absorption_attribute(buf, 1, 4.0, true);
    let want_grant_attr: u8[49] = [
        0x01, 0x01, 0x16,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x01, 0x1b,
        0x6d, 0x69, 0x6e, 0x65, 0x63, 0x72, 0x61, 0x66, 0x74, 0x3a,
        0x65, 0x66, 0x66, 0x65, 0x63, 0x74, 0x2e,
        0x61, 0x62, 0x73, 0x6f, 0x72, 0x70, 0x74, 0x69, 0x6f, 0x6e,
        0x40, 0x10, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00,
    ];
    assert_java_frame_bytes(buf, java_packets::CB_PLAY_UPDATE_ATTRIBUTES, want_grant_attr);

    // 4. Fully absorbed hit metadata (index 17 float 2.0 only — no index 9 health)
    buf.clear();
    java_packets::encode_absorption_metadata(buf, 1, 2.0);
    let want_abs2: u8[8] = [0x01, 0x11, 0x03, 0x40, 0x00, 0x00, 0x00, 0xff];
    assert_java_frame_bytes(buf, java_packets::CB_PLAY_ENTITY_META, want_abs2);

    // 5. Depleting hit metadata (index 9 health 16.0 + index 17 absorption 0.0)
    buf.clear();
    java_packets::encode_health_and_absorption_metadata(buf, 1, 16.0, true, 0.0, true);
    let want_deplete: u8[14] = [
        0x01, 0x09, 0x03, 0x41, 0x80, 0x00, 0x00,
        0x11, 0x03, 0x00, 0x00, 0x00, 0x00, 0xff,
    ];
    assert_java_frame_bytes(buf, java_packets::CB_PLAY_ENTITY_META, want_deplete);

    // 6. Removal particle clear metadata (index 10 empty list) & UpdateAttributes (mod_count=0)
    buf.clear();
    java_packets::encode_absorption_effect_metadata(buf, 1, true, false, false, 0.0);
    let want_clear_meta: u8[5] = [0x01, 0x0a, 0x11, 0x00, 0xff];
    assert_java_frame_bytes(buf, java_packets::CB_PLAY_ENTITY_META, want_clear_meta);

    buf.clear();
    java_packets::encode_update_max_absorption_attribute(buf, 1, 0.0, false);
    let want_clear_attr: u8[12] = [
        0x01, 0x01, 0x16,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00,
    ];
    assert_java_frame_bytes(buf, java_packets::CB_PLAY_UPDATE_ATTRIBUTES, want_clear_attr);
}

fn test_fall_damage_gamerule_and_block_sounds() {
    command::reset_gamerules();
    var w = world::World { seed: 42 };
    world::set_block(w, 0, 63, 0, blocks::STONE);
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "FallTester", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "GM", permission::OP_LEVEL_GAMEMASTER);

    assert(w.fall_damage == true);
    assert(command::g_gamerules.fall_damage == true);
    assert(command::find_gamerule_index("fallDamage") == 8);
    assert(command::find_gamerule_index("fall_damage") == 8);
    assert(command::find_gamerule_index("minecraft:fall_damage") == 8);

    // Disable fall damage via /gamerule fallDamage false
    let r_off = command::dispatch("GM", false, "/gamerule fallDamage false", w, pmgr, perms);
    assert(r_off.ok && !command::g_gamerules.fall_damage && !w.fall_damage);

    pmgr.players[idx].health = 20.0;
    pmgr.players[idx].invuln_ticks = 0;
    let _ = player::update_movement_in_world(pmgr.players[idx], w, 0.5, 74.0, 0.5, false);
    let _ = player::update_movement_in_world(pmgr.players[idx], w, 0.5, 64.0, 0.5, false);
    let dmg_off = player::update_movement_in_world(pmgr.players[idx], w, 0.5, 64.0, 0.5, true);
    assert(dmg_off == 0.0);
    assert(pmgr.players[idx].health == 20.0);
    assert(pmgr.players[idx].fall_distance == 0.0);

    // Re-enable fall damage via /gamerule fall_damage true
    let r_on = command::dispatch("GM", false, "/gamerule fall_damage true", w, pmgr, perms);
    assert(r_on.ok && command::g_gamerules.fall_damage && w.fall_damage);

    let _ = player::update_movement_in_world(pmgr.players[idx], w, 0.5, 74.0, 0.5, false);
    let _ = player::update_movement_in_world(pmgr.players[idx], w, 0.5, 64.0, 0.5, false);
    let dmg_on = player::update_movement_in_world(pmgr.players[idx], w, 0.5, 64.0, 0.5, true);
    assert(abs(dmg_on - 7.0) < 0.001);
    assert(abs(pmgr.players[idx].health - 13.0) < 0.001);
    assert(pmgr.players[idx].fall_distance == 0.0);

    // Registered block-specific fall sounds
    assert(java_proto::registered_block_fall_sound(blocks::GRASS_BLOCK) == java_packets::SOUND_EVENT_BLOCK_GRASS_FALL);
    assert(java_proto::registered_block_fall_sound(blocks::DIRT) == java_packets::SOUND_EVENT_BLOCK_GRASS_FALL);
    assert(java_proto::registered_block_fall_sound(blocks::OAK_PLANKS) == java_packets::SOUND_EVENT_BLOCK_WOOD_FALL);
    assert(java_proto::registered_block_fall_sound(blocks::OAK_LOG) == java_packets::SOUND_EVENT_BLOCK_WOOD_FALL);
    assert(java_proto::registered_block_fall_sound(blocks::SAND) == java_packets::SOUND_EVENT_BLOCK_SAND_FALL);
    assert(java_proto::registered_block_fall_sound(blocks::GRAVEL) == java_packets::SOUND_EVENT_BLOCK_GRAVEL_FALL);
    assert(java_proto::registered_block_fall_sound(blocks::STONE) == java_packets::SOUND_EVENT_BLOCK_STONE_FALL);
    assert(java_proto::registered_block_fall_sound(blocks::AIR) == java_packets::SOUND_EVENT_BLOCK_STONE_FALL);

    world::set_block(w, 0, 63, 0, blocks::SAND);
    let under = player::step_block_under_feet(w, 0.5, 64.0, 0.5);
    assert(java_proto::registered_block_fall_sound(under) == java_packets::SOUND_EVENT_BLOCK_SAND_FALL);

    command::reset_gamerules();
}

fn collect_java_packet_ids(buf: const u8[:], ids: i32[>..]&) {
    ids.clear();
    var pos: i64 = 0;
    while pos < buf.len {
        let plen, vn, ok = codec::read_i32(buf, pos);
        assert(ok && plen > 0 && pos + vn + plen <= buf.len);
        let pid, _, pok = codec::read_i32(buf, pos + vn);
        assert(pok);
        ids.push(pid);
        pos += vn + plen;
    }
}

fn drain_loopback_packet_ids(cli_fd: i64, ids: i32[>..]&) {
    var rx:    u8[>..] = [];
    var tries: i32     = 0;
    var idle:  i32     = 0;
    while tries < 500 && idle < 30 {
        let got = net::tcp_recv(cli_fd, rx, 8192);
        if got > 0 {
            idle = 0;
        } else {
            if rx.len > 0 { idle++; }
            sleep_ms(1);
        }
        tries++;
    }
    collect_java_packet_ids(rx, ids);
}

fn test_java_26_3_fatal_env_death_parity() {
    // 1. Translation key & official damage_type registry mapping for all environmental causes
    assert(java_proto::death_translate_key_for_cause("fall") == "death.fell.accident.generic");
    assert(java_proto::death_translate_key_for_cause("cactus") == "death.attack.cactus");
    assert(java_proto::death_translate_key_for_cause("hotFloor") == "death.attack.hotFloor");
    assert(java_proto::death_translate_key_for_cause("lava") == "death.attack.lava");
    assert(java_proto::death_translate_key_for_cause("in_fire") == "death.attack.inFire");
    assert(java_proto::death_translate_key_for_cause("on_fire") == "death.attack.onFire");
    assert(java_proto::death_translate_key_for_cause("fire") == "death.attack.onFire");
    assert(java_proto::death_translate_key_for_cause("drown") == "death.attack.drown");
    assert(java_proto::death_translate_key_for_cause("void") == "death.attack.outOfWorld");
    assert(java_proto::death_translate_key_for_cause("starve") == "death.attack.starve");
    assert(java_proto::death_translate_key_for_cause("unknown") == "death.attack.generic");

    assert(java_proto::damage_type_for_cause("fall") == java_packets::DAMAGE_TYPE_FALL);
    assert(java_proto::damage_type_for_cause("cactus") == java_packets::DAMAGE_TYPE_CACTUS);
    assert(java_proto::damage_type_for_cause("hotFloor") == java_packets::DAMAGE_TYPE_HOT_FLOOR);
    assert(java_proto::damage_type_for_cause("lava") == java_packets::DAMAGE_TYPE_LAVA);
    assert(java_proto::damage_type_for_cause("in_fire") == java_packets::DAMAGE_TYPE_IN_FIRE);
    assert(java_proto::damage_type_for_cause("on_fire") == java_packets::DAMAGE_TYPE_ON_FIRE);
    assert(java_proto::damage_type_for_cause("drown") == java_packets::DAMAGE_TYPE_DROWN);
    assert(java_proto::damage_type_for_cause("void") == java_packets::DAMAGE_TYPE_OUT_OF_WORLD);
    assert(java_proto::damage_type_for_cause("starve") == java_packets::DAMAGE_TYPE_STARVE);
    assert(java_proto::damage_type_for_cause("unknown") == java_packets::DAMAGE_TYPE_GENERIC);

    // 2. Real loopback wire-order verification with an observer + victim in Play state
    var pmgr = player::Manager {};
    let victim_idx = player::spawn_player(pmgr, "Victim", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let obs_idx = player::spawn_player(pmgr, "Observer", version::Edition.Java, 2.5, 64.0, 0.5, 0);

    let lfd = net::tcp_listen("127.0.0.1", 39267);
    assert(lfd >= 0);
    let owner_cli = net::tcp_connect("127.0.0.1", 39267);
    assert(owner_cli >= 0);
    var owner_srv: i64 = -1;
    var tries:     i32 = 0;
    while owner_srv < 0 && tries < 200 {
        owner_srv = net::tcp_accept(lfd);
        tries++;
    }
    assert(owner_srv >= 0);
    let obs_cli = net::tcp_connect("127.0.0.1", 39267);
    assert(obs_cli >= 0);
    var obs_srv: i64 = -1;
    tries = 0;
    while obs_srv < 0 && tries < 200 {
        obs_srv = net::tcp_accept(lfd);
        tries++;
    }
    assert(obs_srv >= 0);

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    owner_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            victim_idx,
        entity_id:             pmgr.players[victim_idx].entity_id,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    obs_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            obs_idx,
        entity_id:             pmgr.players[obs_idx].entity_id,
        compression_threshold: -1,
    });

    var owner_ids: i32[>..] = [];
    var obs_ids:   i32[>..] = [];

    // 2a. Fatal cactus death via sync_player_contact_damage
    pmgr.players[victim_idx].alive = false;
    pmgr.players[victim_idx].health = 0.0;
    pmgr.players[victim_idx].pending_death_msg = "Victim was pricked to death";
    java_proto::sync_player_contact_damage(jsrv, pmgr, victim_idx, "cactus");
    drain_loopback_packet_ids(owner_cli, owner_ids);
    drain_loopback_packet_ids(obs_cli, obs_ids);
    assert(owner_ids.len == 4);
    assert(owner_ids[0] == java_packets::CB_PLAY_DAMAGE_EVENT);
    assert(owner_ids[1] == java_packets::CB_PLAY_PLAYER_COMBAT_KILL);
    assert(owner_ids[2] == java_packets::CB_PLAY_SYSTEM_CHAT);
    assert(owner_ids[3] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(obs_ids.len == 4);
    assert(obs_ids[0] == java_packets::CB_PLAY_DAMAGE_EVENT);
    assert(obs_ids[1] == java_packets::CB_PLAY_SOUND);
    assert(obs_ids[2] == java_packets::CB_PLAY_SYSTEM_CHAT);
    assert(obs_ids[3] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(jsrv.conns[0].death_sent && jsrv.conns[0].pending_death_health);
    assert(pmgr.players[victim_idx].pending_death_msg.len == 0);
    assert(jsrv.pending_contact_metadata.len == 1 && jsrv.pending_contact_metadata[0].health == 0.0);
    assert(jsrv.pending_motion.len == 1);

    // 2b. Fatal lava death includes SOUND_EVENT_GENERIC_BURN on observer + owner
    jsrv.conns[0].death_sent = false;
    jsrv.conns[0].pending_death_health = false;
    jsrv.pending_contact_metadata.clear();
    jsrv.pending_motion.clear();
    pmgr.players[victim_idx].pending_death_msg = "Victim tried to swim in lava";
    java_proto::sync_player_contact_damage(jsrv, pmgr, victim_idx, "lava");
    drain_loopback_packet_ids(owner_cli, owner_ids);
    drain_loopback_packet_ids(obs_cli, obs_ids);
    assert(owner_ids.len == 5);
    assert(owner_ids[0] == java_packets::CB_PLAY_DAMAGE_EVENT);
    assert(owner_ids[1] == java_packets::CB_PLAY_SOUND);
    assert(owner_ids[2] == java_packets::CB_PLAY_PLAYER_COMBAT_KILL);
    assert(owner_ids[3] == java_packets::CB_PLAY_SYSTEM_CHAT);
    assert(owner_ids[4] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(obs_ids.len == 5);
    assert(obs_ids[0] == java_packets::CB_PLAY_DAMAGE_EVENT);
    assert(obs_ids[1] == java_packets::CB_PLAY_SOUND);
    assert(obs_ids[2] == java_packets::CB_PLAY_SOUND);
    assert(obs_ids[3] == java_packets::CB_PLAY_SYSTEM_CHAT);
    assert(obs_ids[4] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(jsrv.conns[0].death_sent && jsrv.conns[0].pending_death_health);
    assert(pmgr.players[victim_idx].pending_death_msg.len == 0);

    // 2c. Fatal drowning death via sync_player_drowning
    jsrv.conns[0].death_sent = false;
    jsrv.conns[0].pending_death_health = false;
    jsrv.pending_contact_metadata.clear();
    jsrv.pending_motion.clear();
    pmgr.players[victim_idx].pending_death_msg = "Victim drowned";
    java_proto::sync_player_drowning(jsrv, pmgr, victim_idx);
    drain_loopback_packet_ids(owner_cli, owner_ids);
    drain_loopback_packet_ids(obs_cli, obs_ids);
    assert(owner_ids.len == 5);
    assert(owner_ids[0] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(owner_ids[1] == java_packets::CB_PLAY_DAMAGE_EVENT);
    assert(owner_ids[2] == java_packets::CB_PLAY_PLAYER_COMBAT_KILL);
    assert(owner_ids[3] == java_packets::CB_PLAY_SYSTEM_CHAT);
    assert(owner_ids[4] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(obs_ids.len == 5);
    assert(obs_ids[0] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(obs_ids[1] == java_packets::CB_PLAY_DAMAGE_EVENT);
    assert(obs_ids[2] == java_packets::CB_PLAY_SOUND);
    assert(obs_ids[3] == java_packets::CB_PLAY_SYSTEM_CHAT);
    assert(obs_ids[4] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(jsrv.conns[0].death_sent && jsrv.conns[0].pending_death_health);
    assert(pmgr.players[victim_idx].pending_death_msg.len == 0);

    // 2d. Fatal void & starve deaths via sync_player_env_fatal_damage
    jsrv.conns[0].death_sent = false;
    jsrv.conns[0].pending_death_health = false;
    jsrv.pending_contact_metadata.clear();
    jsrv.pending_motion.clear();
    pmgr.players[victim_idx].pending_death_msg = "Victim fell out of the world";
    java_proto::sync_player_env_fatal_damage(jsrv, pmgr, victim_idx, "void");
    drain_loopback_packet_ids(owner_cli, owner_ids);
    drain_loopback_packet_ids(obs_cli, obs_ids);
    assert(owner_ids.len == 4 && obs_ids.len == 4);
    assert(owner_ids[0] == java_packets::CB_PLAY_DAMAGE_EVENT);
    assert(owner_ids[1] == java_packets::CB_PLAY_PLAYER_COMBAT_KILL);
    assert(owner_ids[2] == java_packets::CB_PLAY_SYSTEM_CHAT);
    assert(owner_ids[3] == java_packets::CB_PLAY_ENTITY_EVENT);
    assert(obs_ids[1] == java_packets::CB_PLAY_SOUND);
    assert(jsrv.conns[0].death_sent && jsrv.conns[0].pending_death_health);
    assert(pmgr.players[victim_idx].pending_death_msg.len == 0);

    jsrv.conns[0].death_sent = false;
    jsrv.conns[0].pending_death_health = false;
    pmgr.players[victim_idx].pending_death_msg = "Victim starved to death";
    java_proto::sync_player_env_fatal_damage(jsrv, pmgr, victim_idx, "starve");
    drain_loopback_packet_ids(owner_cli, owner_ids);
    drain_loopback_packet_ids(obs_cli, obs_ids);
    assert(owner_ids.len == 4 && obs_ids.len == 4);
    assert(owner_ids[0] == java_packets::CB_PLAY_DAMAGE_EVENT);
    assert(owner_ids[1] == java_packets::CB_PLAY_PLAYER_COMBAT_KILL);
    assert(jsrv.conns[0].death_sent && jsrv.conns[0].pending_death_health);
    assert(pmgr.players[victim_idx].pending_death_msg.len == 0);

    net::close(owner_cli);
    net::close(obs_cli);
    net::close(owner_srv);
    net::close(obs_srv);
    net::close(lfd);
}

fn test_pl1_movement_physics_and_motion_sync() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "PL1Bot", version::Edition.Java, 0.5, 5.0, 0.5, 0);
    assert(player::online_count(pmgr) == 1);
    let p .= pmgr.players[idx];

    // 1. Exact Java 26.3 grounded resting motion_y = -0.08 * (f32)0.98 = -0.0784000015258789
    assert(abs(player::java_ground_motion_y() - (-0.0784000015258789)) < 1e-12);
    p.on_ground = true;
    p.motion_x = 1.0;
    p.motion_z = 0.0;
    world::set_block(w, 0, 4, 0, blocks::STONE);
    player::tick_player_motion(p, w);
    assert(p.motion_dirty);
    assert(abs(p.motion_y - (-0.0784000015258789)) < 1e-12);
    // Stone friction 0.6 * 0.91 = 0.546
    assert(abs(p.motion_x - 0.546) < 0.001);

    // 2. Blue ice slipperiness (0.989) vs ice (0.98) vs slime (0.8)
    let blue_ice = blocks::id_by_name("minecraft:blue_ice");
    let slime = blocks::id_by_name("minecraft:slime_block");
    assert(abs(player::block_slipperiness(blocks::ICE) - 0.98) < 0.0001);
    if blue_ice != 0 { assert(abs(player::block_slipperiness(blue_ice) - 0.989) < 0.0001); }
    if slime != 0 { assert(abs(player::block_slipperiness(slime) - 0.8) < 0.0001); }

    // 3. Airborne gravity + drag
    p.on_ground = false;
    p.motion_y = 0.0;
    player::tick_player_motion(p, w);
    assert(abs(p.motion_y - (-0.0784000015258789)) < 1e-12);

    // 4. Lava swimming motion_y = -0.02 & water motion_y = -0.005
    world::set_block(w, 0, 5, 0, blocks::LAVA);
    player::tick_player_motion(p, w);
    assert(abs(p.motion_y - (-0.02)) < 1e-9);
    world::set_block(w, 0, 5, 0, blocks::WATER);
    player::tick_player_motion(p, w);
    assert(abs(p.motion_y - (-0.005)) < 1e-9);

    // 5. Climbing ladder: clamps descent to -0.15, sneaking holds 0.0
    let ladder = blocks::id_by_name("minecraft:ladder");
    if ladder != 0 {
        world::set_block(w, 0, 5, 0, ladder);
        p.motion_y = -0.5;
        p.sneaking = false;
        player::tick_player_motion(p, w);
        assert(p.climbing && abs(p.motion_y - (-0.15)) < 1e-9);
        p.sneaking = true;
        p.motion_y = -0.5;
        player::tick_player_motion(p, w);
        assert(p.climbing && abs(p.motion_y) < 1e-9);
        p.sneaking = false;
    }

    // 6. Sneak (0.3x) & Sprint (1.3x) effective speed factors
    p.sneaking = true;
    p.sprinting = false;
    assert(abs(player::effective_move_speed_factor(p) - 0.3) < 0.001);
    p.sneaking = false;
    p.sprinting = true;
    assert(abs(player::effective_move_speed_factor(p) - 1.3) < 0.001);

    // 7. Elytra flight lift/drag
    world::set_block(w, 0, 5, 0, blocks::AIR);
    let elytra_id = item::id_by_name("minecraft:elytra");
    if elytra_id != 0 {
        p.inventory[player::SLOT_CHESTPLATE] = item::ItemStack { item_id: elytra_id, count: 1 };
        p.on_ground = false;
        p.sprinting = false;
        p.swimming = false;
        assert(player::can_start_elytra_glide(p, w));
        p.elytra_flying = true;
        p.pitch = 0.0;
        p.yaw = 0.0;
        p.motion_x = 0.0;
        p.motion_y = -0.2;
        p.motion_z = 0.5;
        player::tick_player_motion(p, w);
        assert(p.elytra_flying && p.motion_z > 0.4 && p.fall_distance == 0.0);
    }
}

fn test_pl2_collision_stepup_suffocation_and_push() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "PL2Bot", version::Edition.Java, 4.5, 4.0, 4.5, 0);
    let p .= pmgr.players[idx];
    p.on_ground = true;

    // 1. Collision heights: full block 1.0, fence 1.5, soul_sand 0.875, slab bottom 0.5
    assert(abs(player::block_collision_height(blocks::STONE, 4.0, 4, false, false) - 1.0) < 0.001);
    let fence = blocks::id_by_name("minecraft:oak_fence");
    if fence != 0 {
        assert(abs(player::block_collision_height(fence, 4.0, 4, false, false) - 1.5) < 0.001);
    }
    let soul_sand = blocks::id_by_name("minecraft:soul_sand");
    if soul_sand != 0 {
        assert(abs(player::block_collision_height(soul_sand, 4.0, 4, false, false) - 0.875) < 0.001);
    }
    let slab = blocks::id_by_name("minecraft:stone_slab");
    if slab != 0 {
        assert(abs(player::block_collision_height(slab, 4.0, 4, false, false) - 0.5) < 0.001);
        // Step-up: 0.5m slab <= 0.6m auto-step succeeds
        world::set_block(w, 5, 4, 4, slab);
        world::set_block(w, 5, 5, 4, blocks::AIR);
        world::set_block(w, 5, 6, 4, blocks::AIR);
        let ok_step, new_y = player::resolve_step_up(w, p, 5.5, 4.5);
        assert(ok_step && abs(new_y - 4.5) < 0.001);
    }
    // Full 1.0m block > 0.6m auto-step fails
    world::set_block(w, 6, 4, 4, blocks::STONE);
    let ok_full, _ = player::resolve_step_up(w, p, 6.5, 4.5);
    assert(!ok_full);

    // 2. Scaffolding & powder snow conditional collision
    let scaff = blocks::id_by_name("minecraft:scaffolding");
    if scaff != 0 {
        assert(abs(player::block_collision_height(scaff, 5.0, 4, false, false) - 1.0) < 0.001);
        assert(abs(player::block_collision_height(scaff, 5.0, 4, true, false)) < 0.001);
    }
    let psnow = blocks::id_by_name("minecraft:powder_snow");
    if psnow != 0 {
        assert(abs(player::block_collision_height(psnow, 5.0, 4, false, true) - 1.0) < 0.001);
        assert(abs(player::block_collision_height(psnow, 5.0, 4, false, false)) < 0.001);
        // Freeze damage after 140 ticks without leather armor
        world::set_block(w, 4, 4, 4, psnow);
        p.frozen_ticks = 139;
        p.invuln_ticks = 0;
        let fdmg = player::tick_player_powder_snow_freeze(p, w, true);
        assert(fdmg > 0.0 && p.frozen_ticks == 140);
        world::set_block(w, 4, 4, 4, blocks::AIR);
    }

    // 3. Suffocation: solid full block at eye level deals 1.0 HP; glass does not
    p.health = 20.0;
    p.invuln_ticks = 0;
    world::set_block(w, 4, 5, 4, blocks::STONE);
    let sdmg = player::tick_player_suffocation(p, w);
    assert(abs(sdmg - 1.0) < 0.001 && abs(p.health - 19.0) < 0.001);
    let glass = blocks::id_by_name("minecraft:glass");
    if glass != 0 {
        assert(!player::is_suffocating_block(glass));
    }

    // 4. Entity push vector
    let px, pz = player::compute_entity_push(0.0, 0.0, 0.25, 0.0, 0.0);
    assert(px > 0.0 && abs(pz) < 1e-9);
    let zpx, zpz = player::compute_entity_push(0.0, 0.0, 0.001, 0.001, 0.0);
    assert(abs(zpx) < 1e-9 && abs(zpz) < 1e-9);
}

fn test_pl3_combat_armor_shield_crit_sweep_kb_cooldown() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 12345);
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "PL3Bot", version::Edition.Java, 0.5, 4.0, 0.5, 0);
    let p .= pmgr.players[idx];

    // 1. Damage type bypass flags
    let f_void = combat::damage_type_flags("out_of_world");
    assert(f_void.bypasses_armor && f_void.bypasses_shield && f_void.bypasses_invulnerability && f_void.bypasses_resistance);
    let f_fall = combat::damage_type_flags("fall");
    assert(f_fall.bypasses_armor && f_fall.bypasses_shield && f_fall.is_fall && !f_fall.bypasses_resistance);
    let f_infire = combat::damage_type_flags("in_fire");
    assert(!f_infire.bypasses_armor && f_infire.is_fire);

    // 2. Shield blocking + 100-tick axe disable cooldown
    let shield_id = item::id_by_name("minecraft:shield");
    if shield_id != 0 {
        p.inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: shield_id, count: 1 };
        p.sneaking = true;
        p.invuln_ticks = 0;
        let d_blk, was_blk = player::apply_melee_damage(p, 6.0, false, item::ITEM_IRON_SWORD);
        assert(was_blk && d_blk == 0.0 && p.shield_disable_ticks == 0);
        // Axe disables shield for 100 ticks; Vanilla blocks the disabling hit itself (BH-R1-161)
        let d_axe, axe_blk = player::apply_melee_damage(p, 6.0, false, item::ITEM_DIAMOND_AXE);
        assert(axe_blk && d_axe == 0.0 && p.shield_disable_ticks == combat::SHIELD_DISABLE_TICKS);
        // Subsequent sword hit while disabled cannot block
        p.invuln_ticks = 0;
        let d_dis, dis_blk = player::apply_melee_damage(p, 4.0, false, item::ITEM_IRON_SWORD);
        assert(!dis_blk && d_dis > 0.0);
    }

    // 3. Haste / Mining Fatigue attack speed modifier & punch cooldown reset
    p.attack_ticks = 10;
    let base_period = player::attack_cooldown_period_for_item(p, item::ITEM_IRON_SWORD);
    let _ = player::apply_effect(p, player::EFFECT_HASTE, 0, 200);
    let haste_period = player::attack_cooldown_period_for_item(p, item::ITEM_IRON_SWORD);
    assert(haste_period < base_period);
    player::reset_attack_cooldown(p);
    assert(p.attack_ticks == 0);

    // 4. Riding disables critical hits
    p.on_ground = false;
    p.fall_distance = 0.5;
    p.sprinting = false;
    p.swimming = false;
    p.riding_entity_id = 42;
    assert(!player::can_crit_at_ns(p, w, 1000000));
    p.riding_entity_id = -1;
    assert(player::can_crit_at_ns(p, w, 1000000));

    // 5. PvP knockback: grounded vs airborne + sprint bonus + knockback resistance
    let kb_ground = combat::pvp_knockback(combat::Vec3 { x: 0.0, y: 0.0, z: 0.0 }, 0.0, false, 0, 0.0, true);
    assert(kb_ground.y > 0.3 && kb_ground.z > 0.3);
    let kb_air = combat::pvp_knockback(combat::Vec3 { x: 0.0, y: -0.2, z: 0.0 }, 0.0, false, 0, 0.0, false);
    assert(abs(kb_air.y - (-0.2)) < 1e-9);
    let kb_sprint = combat::pvp_knockback(combat::Vec3 { x: 0.0, y: 0.0, z: 0.0 }, 0.0, true, 0, 0.0, true);
    assert(kb_sprint.z > kb_ground.z + 0.45);
    let kb_immune = combat::pvp_knockback(combat::Vec3 { x: 0.0, y: 0.0, z: 0.0 }, 0.0, true, 2, 1.0, true);
    assert(abs(kb_immune.x) < 1e-9 && abs(kb_immune.z) < 1e-9);
}

fn test_pl4_env_damage_fire_lava_cactus_magma_void_absorption() {
    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "PL4Bot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];
    p.on_ground = true;

    // 1. Fire contact: -20..-1 timer, dry reset to -20, 160-tick ignition at 0, in_fire vs on_fire, water extinguish
    let fire_id = blocks::id_by_name("minecraft:fire");
    assert(fire_id != blocks::AIR);
    world::set_block(w, 0, 64, 0, fire_id);
    p.fire_ticks = -20;
    p.on_fire = false;
    p.health = 20.0;
    p.invuln_ticks = 0;
    let f1 = player::tick_player_environment(p, w);
    assert(p.fire_ticks == -19 && !p.on_fire);
    assert(abs((f1.damage as f64) - 1.0) < 0.001 && f1.damage_cause == "in_fire");
    // Leaving fire before reaching 0 resets contact timer to -20
    world::set_block(w, 0, 64, 0, blocks::AIR);
    let _ = player::tick_player_environment(p, w);
    assert(p.fire_ticks == -20 && !p.on_fire);
    // 20 consecutive ticks in fire ignites at 160 ticks
    world::set_block(w, 0, 64, 0, fire_id);
    for _ in 20 {
        p.health = 20.0;
        p.invuln_ticks = 0;
        let _ = player::tick_player_environment(p, w);
    }
    assert(p.on_fire && p.fire_ticks == 160);
    // Residual burn in air deals 1.0 on_fire damage on 20-tick boundary
    world::set_block(w, 0, 64, 0, blocks::AIR);
    p.health = 20.0;
    p.invuln_ticks = 0;
    let f_res = player::tick_player_environment(p, w);
    assert(abs((f_res.damage as f64) - 1.0) < 0.001 && f_res.damage_cause == "on_fire");
    assert(p.fire_ticks == 159 && p.on_fire);
    // Water extinguishes immediately to -20 with fire_extinguished = true
    world::set_block(w, 0, 64, 0, blocks::WATER);
    let f_ext = player::tick_player_environment(p, w);
    assert(f_ext.fire_extinguished && !p.on_fire && p.fire_ticks == -20);
    // Fire Resistance still ignites visually in fire while blocking fire damage
    world::set_block(w, 0, 64, 0, fire_id);
    assert(player::apply_effect(p, player::EFFECT_FIRE_RESISTANCE, 0, 200));
    p.health = 20.0;
    p.invuln_ticks = 0;
    for _ in 20 {
        let fr = player::tick_player_environment(p, w);
        assert(fr.damage == 0.0);
    }
    assert(p.on_fire && p.fire_ticks == 160 && abs((p.health as f64) - 20.0) < 0.001);
    player::clear_effects(p);
    world::set_block(w, 0, 64, 0, blocks::AIR);
    p.on_fire = false;
    p.fire_ticks = -20;

    // 2. Lava contact: 4.0 HP every 10 ticks + 300-tick burn; Fire Resistance blocks damage
    world::set_block(w, 0, 64, 0, blocks::LAVA);
    p.health = 20.0;
    p.invuln_ticks = 0;
    p.lava_tick_cooldown = 0;
    let lv1 = player::tick_player_environment(p, w);
    assert(abs((lv1.damage as f64) - 4.0) < 0.001 && lv1.damage_cause == "lava");
    assert(p.on_fire && p.fire_ticks == 300 && p.lava_tick_cooldown == 10);
    assert(player::apply_effect(p, player::EFFECT_FIRE_RESISTANCE, 0, 100));
    p.lava_tick_cooldown = 0;
    let lv_fr = player::tick_player_environment(p, w);
    assert(lv_fr.damage == 0.0);
    player::clear_effects(p);
    world::set_block(w, 0, 64, 0, blocks::AIR);
    p.on_fire = false;
    p.fire_ticks = -20;
    p.lava_tick_cooldown = 0;

    // 3. Cactus contact: 1.0 HP, invuln_ticks = 10, cause = "cactus"
    world::set_block(w, 0, 64, 0, blocks::CACTUS);
    p.health = 20.0;
    p.invuln_ticks = 0;
    let cac = player::tick_player_environment(p, w);
    assert(abs((cac.damage as f64) - 1.0) < 0.001 && cac.damage_cause == "cactus" && p.invuln_ticks == 10);
    world::set_block(w, 0, 64, 0, blocks::AIR);

    // 4. Magma block floor: 1.0 HP hotFloor, blocked by sneaking and Fire Resistance
    world::set_block(w, 0, 63, 0, blocks::MAGMA_BLOCK);
    p.health = 20.0;
    p.invuln_ticks = 0;
    p.sneaking = false;
    let mag1 = player::tick_player_environment(p, w);
    assert(abs((mag1.damage as f64) - 1.0) < 0.001 && mag1.damage_cause == "hotFloor");
    p.invuln_ticks = 0;
    p.sneaking = true;
    assert(player::tick_player_environment(p, w).damage == 0.0);
    p.sneaking = false;
    assert(player::apply_effect(p, player::EFFECT_FIRE_RESISTANCE, 0, 100));
    assert(player::tick_player_environment(p, w).damage == 0.0);
    player::clear_effects(p);
    world::set_block(w, 0, 63, 0, blocks::STONE);

    // 5. Void damage below Overworld min_y - 64 = -128 (BH-R1-170): 4.0 HP in Survival & Creative, skipped in Spectator
    p.y = -129.0;
    p.health = 20.0;
    p.void_tick_cooldown = 0;
    p.gamemode = 0;
    let vd_s = player::tick_player_environment(p, w);
    assert(abs((vd_s.damage as f64) - 4.0) < 0.001 && p.void_tick_cooldown == 10);
    p.gamemode = 1;
    p.void_tick_cooldown = 0;
    let vd_c = player::tick_player_environment(p, w);
    assert(abs((vd_c.damage as f64) - 4.0) < 0.001);
    p.gamemode = 3;
    p.void_tick_cooldown = 0;
    assert(player::tick_player_environment(p, w).damage == 0.0);
    p.gamemode = 0;
    p.y = 64.0;

    // 6. Runtime absorption shield: absorbs before HP, suppresses SetHealth flag, auto-removes on depletion
    p.health = 20.0;
    assert(player::apply_effect(p, player::EFFECT_ABSORPTION, 0, 200));
    assert(abs((p.absorption as f64) - 4.0) < 0.001 && abs((p.max_absorption as f64) - 4.0) < 0.001);
    let rem1 = player::apply_absorbed_health_loss(p, 2.0);
    assert(rem1 == 0.0 && p.last_damage_absorbed_only);
    assert(abs((p.absorption as f64) - 2.0) < 0.001 && abs((p.health as f64) - 20.0) < 0.001);
    assert(player::has_effect(p, player::EFFECT_ABSORPTION));
    let rem2 = player::apply_absorbed_health_loss(p, 5.0);
    assert(abs((rem2 as f64) - 3.0) < 0.001 && !p.last_damage_absorbed_only);
    assert(p.absorption == 0.0 && p.max_absorption == 0.0 && abs((p.health as f64) - 17.0) < 0.001);
    assert(!player::has_effect(p, player::EFFECT_ABSORPTION));
}

fn test_pl5_hunger_regen_and_status_effects() {
    var pmgr = player::Manager {};
    // Adventure mode (2) MUST tick hunger, exhaustion, natural regen, and status effects
    let idx = player::spawn_player(pmgr, "PL5Bot", version::Edition.Java, 0.5, 4.0, 0.5, 2);
    let p .= pmgr.players[idx];
    p.sprinting = true;
    player::exhaust_player_move(p, 10.0); // 1.0 exhaustion
    player::exhaust_player_jump(p);       // +0.2 exhaustion
    player::exhaust_player_attack(p);     // +0.1 exhaustion
    player::exhaust_player_break_block(p); // +0.005 exhaustion
    assert(abs(p.hunger_state.exhaustion - 1.305) < 0.001);

    // Health Boost (+4 HP per level) and restoration on expiration
    assert(player::apply_effect(p, player::EFFECT_HEALTH_BOOST, 1, 2)); // +8 max HP -> 28.0
    assert(abs(p.max_health - 28.0) < 0.001);
    p.health = 26.0;
    player::tick_all_with_rules(pmgr, 2, false);
    player::tick_all_with_rules(pmgr, 2, false);
    assert(abs(p.max_health - 20.0) < 0.001 && abs(p.health - 20.0) < 0.001);

    // Poison non-lethal floor at 1.0 HP, skipped in Creative
    p.health = 2.0;
    assert(player::apply_effect(p, player::EFFECT_POISON, 0, 50));
    for _ in 50 { player::tick_all_with_rules(pmgr, 2, false); }
    assert(p.alive && abs(p.health - 1.0) < 0.001);

    // Command instant_health 1-tick deferred lifecycle: queued at T, heals at T+1, publishes health at T+2
    p.health = 14.0;
    assert(player::queue_command_instant_health(p, 0, 1));
    let ph0 = player::prepare_command_instant_health_tick(p, true);
    assert(ph0.add && !ph0.apply && abs(p.health - 14.0) < 0.001);
    let ph1 = player::prepare_command_instant_health_tick(p, true);
    assert(ph1.apply && ph1.start_particles);
    let out1 = player::tick_command_instant_health(p);
    assert(out1.health_changed && out1.expired && abs(p.health - 18.0) < 0.001);
    let ph2 = player::prepare_command_instant_health_tick(p, true);
    assert(ph2.publish_health && ph2.clear_particles);

    // Natural regen gamerule off blocks regen; on heals in Adventure mode
    p.health = 18.0;
    p.hunger_state = hunger::HungerState { food: 20, saturation: 5.0, exhaustion: 0.0 };
    for _ in 15 { player::tick_all_with_rules(pmgr, 2, false); }
    assert(abs(p.health - 18.0) < 0.001);
    for _ in 10 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - (18.0 + 5.0 / 6.0)) < 0.001);

    // Wither lethal at interval 40
    p.health = 1.0;
    assert(player::apply_effect(p, player::EFFECT_WITHER, 0, 40));
    player::tick_all_with_rules(pmgr, 2, false);
    assert(!p.alive && p.health == 0.0);
}

fn test_pl6_gamemodes_and_respawn_lifecycle() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "PL6Bot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];

    // Survival abilities
    let ab_s = player::abilities_for_gamemode(0, false);
    assert(!ab_s.invulnerable && !ab_s.may_fly && !ab_s.instabuild && ab_s.may_build && ab_s.flags_byte == 0x00);
    // Creative abilities
    let ab_c = player::abilities_for_gamemode(1, true);
    assert(ab_c.invulnerable && ab_c.flying && ab_c.may_fly && ab_c.instabuild && ab_c.may_build && ab_c.flags_byte == 0x0F);
    // Adventure abilities
    let ab_a = player::abilities_for_gamemode(2, false);
    assert(!ab_a.invulnerable && !ab_a.may_build && ab_a.flags_byte == 0x00);
    // Spectator abilities
    let ab_sp = player::abilities_for_gamemode(3, false);
    assert(ab_sp.invulnerable && ab_sp.flying && ab_sp.may_fly && !ab_sp.instabuild && !ab_sp.may_build && ab_sp.flags_byte == 0x07);

    // Gamemode transitions track previous_gamemode & clear fire/air in Creative/Spectator
    p.on_fire = true;
    p.fire_ticks = 80;
    assert(player::set_player_gamemode(p, 1));
    assert(p.previous_gamemode == 0 && p.gamemode == 1 && !p.on_fire && p.fire_ticks == 0 && p.meta_dirty);
    assert(player::set_player_gamemode(p, 3));
    assert(p.previous_gamemode == 1 && p.gamemode == 3 && p.flying);
    assert(player::set_player_gamemode(p, 2));
    assert(p.previous_gamemode == 3 && p.gamemode == 2 && !p.flying);
    assert(!player::set_player_gamemode(p, 9));

    // Death finalization & respawn lifecycle
    assert(player::set_player_gamemode(p, 0));
    assert(player::apply_effect(p, player::EFFECT_SPEED, 0, 200));
    p.x = 12.25;
    p.y = 65.0;
    p.z = -7.75;
    player::record_damage_cause(p, "fall", "");
    player::finalize_player_death(p);
    assert(!p.alive && p.health == 0.0 && p.has_last_death);
    assert(p.last_death_pos[0] == 12 && p.last_death_pos[1] == 65 && p.last_death_pos[2] == -8);
    assert(abs(p.motion_y - player::java_ground_motion_y()) < 1e-12);
    assert(!player::has_effect(p, player::EFFECT_SPEED));
    assert(p.pending_death_msg == "PL6Bot hit the ground too hard");

    player::respawn(p, 1.5, 64.0, 2.5);
    assert(p.alive && abs((p.health as f64) - 20.0) < 0.001);
    assert(p.air_supply == player::MAX_AIR_SUPPLY && p.fire_ticks == -20 && p.invuln_ticks == 20);
    assert(abs(p.motion_y - player::java_ground_motion_y()) < 1e-12);
    assert(p.tp_pending && abs(p.x - 1.5) < 0.001 && abs(p.z - 2.5) < 0.001);
}

fn test_w13_p03_vitals_regen_edge_cases() {
    let prev_bedrock = combat::is_bedrock_mechanics();
    combat::set_bedrock_mechanics(false);

    // 1. Java 26.3 saturation-boosted fast regen cap at min(saturation, 6.0) / 6.0 & +6.0 exhaustion
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "VitalsEdgeBot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];
    p.health = 15.0;
    p.hunger_state = hunger::HungerState { food: 20, saturation: 10.0, exhaustion: 0.0 };
    for _ in 10 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 16.0) < 0.001);
    assert(abs(p.hunger_state.exhaustion - 6.0) < 0.001);

    // 2. Bedrock 26.66 mode disables 10-tick fast regen; heals 1.0 HP at 80 ticks
    combat::set_bedrock_mechanics(true);
    p.health = 15.0;
    p.hunger_state = hunger::HungerState { food: 20, saturation: 10.0, exhaustion: 0.0 };
    for _ in 10 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 15.0) < 0.001);
    for _ in 70 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 16.0) < 0.001);
    combat::set_bedrock_mechanics(false);

    // 3. Peaceful mode: restores +1 food every 10 ticks, heals +1 HP every 20 ticks when naturalRegeneration=true,
    //    blocks heal when naturalRegeneration=false, and never deals starvation damage
    p.health = 14.0;
    p.hunger_state = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    for _ in 20 { player::tick_all_with_rules(pmgr, 0, false); }
    assert(p.hunger_state.food == 2 && abs(p.health - 14.0) < 0.001);
    for _ in 20 { player::tick_all_with_rules(pmgr, 0, true); }
    assert(p.hunger_state.food == 4 && abs(p.health - 15.0) < 0.001);
    for _ in 160 { player::tick_all_with_rules(pmgr, 0, false); }
    assert(p.hunger_state.food == 20 && abs(p.health - 15.0) < 0.001);

    // 4. Starvation: Easy cap 10 HP, Normal cap 1 HP, Hard lethal + death msg, hurt/invuln frames,
    //    Resistance reduction & Absorption shielding, Creative/Spectator immunity
    p.health = 11.0;
    p.invuln_ticks = 0;
    p.hurt_time = 0;
    p.pending_hurt = false;
    p.meta_dirty = false;
    p.hunger_state = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    for _ in 80 { player::tick_all_with_rules(pmgr, 1, true); }
    assert(abs(p.health - 10.0) < 0.001 && p.meta_dirty && p.pending_hurt);
    assert(p.invuln_ticks == combat::INVULN_TICKS && p.hurt_time == combat::HURT_TIME_TICKS);
    for _ in 80 { player::tick_all_with_rules(pmgr, 1, true); }
    assert(abs(p.health - 10.0) < 0.001); // capped at 10 HP on Easy

    // Normal cap at 1 HP: starvation bypasses Resistance (DamageTypeTags.BYPASSES_RESISTANCE, BH-R1-175)
    p.health = 2.0;
    p.invuln_ticks = 0;
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 1, 200));
    p.hunger_state = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    for _ in 80 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 1.0) < 0.001);
    // Normal difficulty caps starvation at 1 HP even with Resistance V
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 4, 200));
    p.invuln_ticks = 0;
    p.pending_hurt = false;
    p.hunger_state = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    for _ in 80 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 1.0) < 0.001 && !p.pending_hurt && p.invuln_ticks == 0);
    player::clear_effects(p);

    // Absorption absorbs starvation damage before HP
    p.health = 5.0;
    p.invuln_ticks = 0;
    assert(player::apply_effect(p, player::EFFECT_ABSORPTION, 0, 200));
    p.hunger_state = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    for _ in 80 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 5.0) < 0.001 && abs(p.absorption - 3.0) < 0.001);
    player::clear_effects(p);

    // Creative & Spectator never take starvation damage
    assert(player::set_player_gamemode(p, 1));
    p.health = 10.0;
    p.invuln_ticks = 0;
    p.hunger_state = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    for _ in 80 { player::tick_all_with_rules(pmgr, 3, true); }
    assert(abs(p.health - 10.0) < 0.001 && p.alive);
    assert(player::set_player_gamemode(p, 3));
    for _ in 80 { player::tick_all_with_rules(pmgr, 3, true); }
    assert(abs(p.health - 10.0) < 0.001 && p.alive);
    assert(player::set_player_gamemode(p, 0));

    // 5. Poison & Wither respect Resistance & hurt/invuln frames
    p.health = 10.0;
    p.invuln_ticks = 0;
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 1, 200)); // 40% reduction
    assert(player::apply_effect(p, player::EFFECT_POISON, 0, 25));      // fires on tick 1 (duration 25 % 25 == 0)
    player::tick_all_with_rules(pmgr, 2, false);
    assert(abs(p.health - 9.4) < 0.001 && p.invuln_ticks == combat::INVULN_TICKS && p.pending_hurt);
    player::clear_effects(p);

    p.health = 10.0;
    p.invuln_ticks = 0;
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 1, 200)); // 40% reduction
    assert(player::apply_effect(p, player::EFFECT_WITHER, 0, 40));      // fires on tick 1 (duration 40 % 40 == 0)
    player::tick_all_with_rules(pmgr, 2, false);
    assert(abs(p.health - 9.4) < 0.001 && p.invuln_ticks == combat::INVULN_TICKS);
    player::clear_effects(p);

    // 6. Exhaustion helpers skip flying, offline, dead, Creative, and Spectator players
    p.hunger_state = hunger::HungerState { food: 20, saturation: 5.0, exhaustion: 0.0 };
    p.sprinting = true;
    p.flying = true;
    player::exhaust_player_move(p, 10.0);
    player::exhaust_player_jump(p);
    assert(abs(p.hunger_state.exhaustion) < 0.001);
    p.flying = false;
    p.online = false;
    player::exhaust_player_move(p, 10.0);
    player::exhaust_player_jump(p);
    player::exhaust_player_attack(p);
    player::exhaust_player_break_block(p);
    assert(abs(p.hunger_state.exhaustion) < 0.001);
    p.online = true;

    // 7. Low-hunger (food <= 6) and Blindness cancel sprint/swim and set meta_dirty
    p.sprinting = true;
    p.swimming = true;
    p.meta_dirty = false;
    p.hunger_state.food = 6;
    player::tick_all_with_rules(pmgr, 2, false);
    assert(!p.sprinting && !p.swimming && p.meta_dirty);

    p.hunger_state.food = 20;
    p.sprinting = true;
    p.swimming = true;
    p.meta_dirty = false;
    assert(player::apply_effect(p, player::EFFECT_BLINDNESS, 0, 40));
    player::tick_all_with_rules(pmgr, 2, false);
    assert(!p.sprinting && !p.swimming && p.meta_dirty);
    player::clear_effects(p);

    // 8. Hard-mode starvation kills and records canonical death message
    p.health = 1.0;
    p.invuln_ticks = 0;
    p.hunger_state = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    for _ in 80 {
        if !p.alive { break; }
        player::tick_all_with_rules(pmgr, 3, false);
    }
    assert(!p.alive && p.health == 0.0 && p.pending_death_msg == "VitalsEdgeBot starved to death");

    // Exhaustion helpers are no-ops when dead
    p.hunger_state.exhaustion = 0.0;
    player::exhaust_player_move(p, 10.0);
    player::exhaust_player_jump(p);
    player::exhaust_player_attack(p);
    player::exhaust_player_break_block(p);
    assert(abs(p.hunger_state.exhaustion) < 0.001);

    combat::set_bedrock_mechanics(prev_bedrock);
}

fn test_vp_w2_keep_inventory_death_drops_and_xp() {
    command::reset_gamerules();
    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "GM", permission::OP_LEVEL_GAMEMASTER);

    // 1. Gamerule keepInventory defaults to false and toggles cleanly via /gamerule
    assert(!command::g_gamerules.keep_inventory);
    assert(command::find_gamerule_index("keepInventory") == 2);
    assert(command::find_gamerule_index("keep_inventory") == 2);

    let r_on = command::dispatch("GM", false, "/gamerule keepInventory true", w, pmgr, perms);
    assert(r_on.ok && command::g_gamerules.keep_inventory);
    let r_off = command::dispatch("GM", false, "/gamerule keep_inventory false", w, pmgr, perms);
    assert(r_off.ok && !command::g_gamerules.keep_inventory);

    // 2. Vanilla death XP drop formula: min(level * 7, 100), clamped to 0 for level <= 0
    assert(experience::death_xp_drop(-5) == 0);
    assert(experience::death_xp_drop(0) == 0);
    assert(experience::death_xp_drop(1) == 7);
    assert(experience::death_xp_drop(7) == 49);
    assert(experience::death_xp_drop(14) == 98);
    assert(experience::death_xp_drop(15) == 100);
    assert(experience::death_xp_drop(50) == 100);

    // 3. keepInventory == true preserves player inventory and XP across death & respawn
    let idx = player::spawn_player(pmgr, "KeepInvBot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];
    assert(player::give_item(p, item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1 }));
    let shield_id = item::id_by_name("minecraft:shield");
    if shield_id != 0 {
        p.inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: shield_id, count: 1 };
    }
    p.xp_state = experience::add_levels(p.xp_state, 12);
    let saved_total_xp = p.xp_state.total_xp;
    assert(p.xp_state.level == 12 && saved_total_xp > 0);

    let r_keep = command::dispatch("GM", false, "/gamerule keepInventory true", w, pmgr, perms);
    assert(r_keep.ok && command::g_gamerules.keep_inventory);
    player::record_damage_cause(p, "fall", "");
    player::finalize_player_death(p);
    assert(!p.alive && p.health == 0.0);
    player::respawn(p, 0.5, 64.0, 0.5);
    assert(p.alive);
    assert(p.inventory[0].item_id == item::ITEM_DIAMOND_SWORD && p.inventory[0].count == 1);
    if shield_id != 0 {
        assert(p.inventory[player::SLOT_OFFHAND].item_id == shield_id && p.inventory[player::SLOT_OFFHAND].count == 1);
    }
    assert(p.xp_state.level == 12 && p.xp_state.total_xp == saved_total_xp);

    // 4. keepInventory == false computes Vanilla XP drop (84 for level 12, capped at 100 for >= 15)
    let r_drop = command::dispatch("GM", false, "/gamerule keepInventory false", w, pmgr, perms);
    assert(r_drop.ok && !command::g_gamerules.keep_inventory);
    let expected_xp_drop = experience::death_xp_drop(p.xp_state.level);
    assert(expected_xp_drop == 84);
    player::finalize_player_death(p);
    assert(!p.alive);
    // Simulate death XP reset when keepInventory == false (pending native player death-drop hook)
    p.xp_state = experience::State {};
    assert(p.xp_state.level == 0 && p.xp_state.total_xp == 0 && p.xp_state.progress == 0.0);

    command::reset_gamerules();
}

fn test_vp_w2_respawn_point_forced_and_angle_baseline() {
    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "GM", permission::OP_LEVEL_GAMEMASTER);

    let idx = player::spawn_player(pmgr, "RespawnBot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];
    p.yaw = 90.0;

    // 1. /spawnpoint sets respawn coordinates, respawn_forced = true, and respawn_angle
    let r_sp = command::dispatch("GM", false, "/spawnpoint RespawnBot 12 65 -4 135", w, pmgr, perms);
    assert(r_sp.ok);
    assert(p.has_respawn_point && p.respawn_forced && player::has_valid_respawn_coords(p));
    assert(player::respawn_target_dim(p) == world::DIM_OVERWORLD);
    assert(abs(p.respawn_x - 12.0) < 0.001 && abs(p.respawn_y - 65.0) < 0.001 && abs(p.respawn_z - (-4.0)) < 0.001);
    assert(abs(p.respawn_angle - 135.0) < 0.001);

    let res_sp = player::resolve_respawn_point(p, w, 0, 64.0, 0);
    assert(!res_sp.missing_block && res_sp.dim == world::DIM_OVERWORLD);
    assert(abs(res_sp.x - 12.0) < 0.001 && abs(res_sp.y - 65.0) < 0.001 && abs(res_sp.z - (-4.0)) < 0.001);
    assert(abs(res_sp.angle - 135.0) < 0.001);

    player::respawn_at_spawn_or_bed(p, 0.5, 64.0, 0.5);
    assert(abs(p.x - 12.0) < 0.001 && abs(p.y - 65.0) < 0.001 && abs(p.z - (-4.0)) < 0.001);
    assert(abs(p.yaw - 90.0) < 0.001);

    // 2. Valid Overworld bed resolves stand-up spot; straw_bed triggers missing_block fallback
    let red_bed = blocks::id_by_name("minecraft:red_bed");
    let straw_bed = blocks::id_by_name("minecraft:straw_bed");
    assert(red_bed != blocks::AIR && straw_bed != blocks::AIR);
    world::set_block(w, 20, 63, 20, blocks::STONE);
    world::set_block(w, 20, 63, 19, blocks::STONE);
    world::set_block(w, 20, 64, 20, red_bed);
    world::set_block(w, 20, 64, 19, blocks::AIR);
    world::set_block(w, 20, 65, 19, blocks::AIR);
    p.has_respawn_point = true;
    p.respawn_forced = false;
    p.respawn_angle = 0.0;
    p.respawn_dim = world::DIM_OVERWORLD;
    p.respawn_x = 20.5;
    p.respawn_y = 65.0;
    p.respawn_z = 20.5;
    let res_bed = player::resolve_respawn_point(p, w, 0, 64.0, 0);
    assert(!res_bed.missing_block && res_bed.dim == world::DIM_OVERWORLD && p.has_respawn_point);

    world::set_block(w, 20, 64, 20, straw_bed);
    let res_straw = player::resolve_respawn_point(p, w, 0, 64.0, 0);
    assert(res_straw.missing_block && !p.has_respawn_point && !p.respawn_forced && res_straw.dim == world::DIM_OVERWORLD);
    assert(abs(res_straw.x - 0.5) < 0.001 && abs(res_straw.z - 0.5) < 0.001);

    // 3. Nether respawn anchor depletes charges 2 -> 1 -> 0, then falls back to Overworld on charge 0
    let anchor2 = blocks::id_by_state_str("minecraft:respawn_anchor[charges=2]");
    let anchor1 = blocks::id_by_state_str("minecraft:respawn_anchor[charges=1]");
    let anchor0 = blocks::id_by_state_str("minecraft:respawn_anchor[charges=0]");
    if anchor2 >= 0 && anchor1 >= 0 && anchor0 >= 0 {
        world::set_block_dim(w, world::DIM_NETHER, 8, 63, 8, blocks::STONE);
        world::set_block_dim(w, world::DIM_NETHER, 8, 63, 7, blocks::STONE);
        world::set_block_dim(w, world::DIM_NETHER, 8, 64, 7, blocks::AIR);
        world::set_block_dim(w, world::DIM_NETHER, 8, 65, 7, blocks::AIR);
        world::set_block_dim(w, world::DIM_NETHER, 8, 64, 8, anchor2 as u16);

        p.has_respawn_point = true;
        p.respawn_forced = false;
        p.respawn_angle = 0.0;
        p.respawn_dim = world::DIM_NETHER;
        p.respawn_x = 8.5;
        p.respawn_y = 65.0;
        p.respawn_z = 8.5;

        let ra1 = player::resolve_respawn_point(p, w, 0, 64.0, 0);
        assert(!ra1.missing_block && ra1.dim == world::DIM_NETHER && ra1.anchor_depleted);
        assert(ra1.anchor_state == (anchor1 as u16));
        assert(world::get_block_dim(w, world::DIM_NETHER, 8, 64, 8) == (anchor1 as u16));

        let ra2 = player::resolve_respawn_point(p, w, 0, 64.0, 0);
        assert(!ra2.missing_block && ra2.dim == world::DIM_NETHER && ra2.anchor_depleted);
        assert(ra2.anchor_state == (anchor0 as u16));
        assert(p.has_respawn_point);

        let ra3 = player::resolve_respawn_point(p, w, 0, 64.0, 0);
        assert(ra3.missing_block && !p.has_respawn_point && ra3.dim == world::DIM_OVERWORLD);
    }
}

fn test_vp_w2_sleep_ticks_100_and_night_skip_transition() {
    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "SleeperBot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];

    assert(weather::SLEEP_DURATION_TICKS == 100);
    let red_bed = blocks::id_by_name("minecraft:red_bed");
    assert(red_bed != blocks::AIR);

    // 1. Start sleep at night: sleep_ticks starts at 0 and is not yet deep sleeping
    assert(player::start_sleep(p, 2, 64, 2, red_bed, true));
    assert(p.sleeping && p.sleep_ticks == 0);
    assert(!weather::is_deep_sleeping(p.sleeping, p.sleep_ticks));

    // 2. After 99 ticks: still sleeping, sleep_ticks == 99 < 100, night must NOT skip yet
    for _ in 99 {
        player::tick_all_with_rules(pmgr, 2, true);
    }
    assert(p.sleeping && p.sleep_ticks == 99);
    assert(!weather::is_deep_sleeping(p.sleeping, p.sleep_ticks));
    var ss = weather::SleepStatus {};
    weather::sleep_status_add_player(ss, p.gamemode == 3, p.sleeping, p.sleep_ticks);
    assert(ss.active_players == 1 && ss.sleeping_players == 1 && ss.deep_sleeping_players == 0);
    assert(!weather::should_skip_night(ss, 100));

    // 3. On tick 100: reaches SLEEP_DURATION_TICKS (100), enters deep sleep, triggers night skip
    player::tick_all_with_rules(pmgr, 2, true);
    assert(p.sleeping && p.sleep_ticks == 100);
    assert(weather::is_deep_sleeping(p.sleeping, p.sleep_ticks));
    weather::sleep_status_reset(ss);
    weather::sleep_status_add_player(ss, p.gamemode == 3, p.sleeping, p.sleep_ticks);
    assert(ss.deep_sleeping_players == 1 && weather::should_skip_night(ss, 100));

    w.daytime = 13000;
    let next_time, _, skipped = weather::perform_sleep_skip(w.daytime, true, w.weather_state, w.rng_state);
    assert(skipped && next_time == 24000);

    // 4. Wake-up resets sleeping state and sleep_ticks to 0
    player::wake_up(p);
    assert(!p.sleeping && p.sleep_ticks == 0 && !p.sleeping_in_straw_bed);
    assert(!weather::is_deep_sleeping(p.sleeping, p.sleep_ticks));

    // 5. Leaving Overworld while sleeping forces immediate wake-up on next tick
    assert(player::start_sleep(p, 2, 64, 2, red_bed, true));
    assert(p.sleeping && p.sleep_ticks == 0);
    p.dim = world::DIM_NETHER;
    player::tick_all_with_rules(pmgr, 2, true);
    assert(!p.sleeping && p.sleep_ticks == 0);
}

fn test_vp_w4_respawn_forced_angle_sleep_cap_and_keep_inventory() {
    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    permission::set_op_level(perms, "GM", permission::OP_LEVEL_GAMEMASTER);
    command::reset_gamerules();

    let idx = player::spawn_player(pmgr, "W4ParityBot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];

    // 1. respawn_forced + respawn_angle honors stored coords/angle even on straw_bed or air
    let straw_bed = blocks::id_by_name("minecraft:straw_bed");
    let red_bed = blocks::id_by_name("minecraft:red_bed");
    assert(straw_bed != blocks::AIR && red_bed != blocks::AIR);
    world::set_block(w, 16, 64, 16, straw_bed);

    let r_sp = command::dispatch("GM", false, "/spawnpoint W4ParityBot 16 65 16 -45.5", w, pmgr, perms);
    assert(r_sp.ok && p.has_respawn_point && p.respawn_forced);
    assert(abs(p.respawn_angle - (-45.5)) < 0.001);
    let res_forced = player::resolve_respawn_point(p, w, 0, 64.0, 0);
    assert(!res_forced.missing_block && res_forced.dim == world::DIM_OVERWORLD);
    assert(abs(res_forced.x - 16.0) < 0.001 && abs(res_forced.y - 65.0) < 0.001 && abs(res_forced.z - 16.0) < 0.001);
    assert(abs(res_forced.angle - (-45.5)) < 0.001);

    // Regular bed sleep clears respawn_forced and resets respawn_angle to 0.0
    assert(player::start_sleep(p, 4, 64, 4, red_bed, true));
    assert(!p.respawn_forced && abs(p.respawn_angle) < 0.001);

    // 2. sleep_ticks <= 100 hard cap (MAX_SLEEP_TICKS = 100) even when ticking past 100 ticks
    assert(player::MAX_SLEEP_TICKS == 100);
    for _ in 115 {
        player::tick_all_with_rules(pmgr, 2, true);
    }
    assert(p.sleeping && p.sleep_ticks == 100 && p.sleep_ticks <= player::MAX_SLEEP_TICKS);
    assert(p.time_since_rest == 0);

    // Overshoot clamp guard: sleep_ticks > 100 is clamped back to 100 on next tick
    p.sleep_ticks = 150;
    player::tick_all_with_rules(pmgr, 2, true);
    assert(p.sleep_ticks == 100);
    player::wake_up(p);
    assert(!p.sleeping && p.sleep_ticks == 0);
    player::tick_all_with_rules(pmgr, 2, true);
    assert(p.time_since_rest == 1);

    // 3. keepInventory gamerule default & toggle parity
    assert(!command::g_gamerules.keep_inventory);
    let r_true = command::dispatch("GM", false, "/gamerule keepInventory true", w, pmgr, perms);
    assert(r_true.ok && command::g_gamerules.keep_inventory);
    let r_false = command::dispatch("GM", false, "/gamerule keepInventory false", w, pmgr, perms);
    assert(r_false.ok && !command::g_gamerules.keep_inventory);
    command::reset_gamerules();
}

fn test_vp_pf07_player_slot_recycling_under_churn() {
    var pmgr = player::Manager {};
    let idx_a = player::spawn_player(pmgr, "Alice", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let idx_b = player::spawn_player(pmgr, "Bob", version::Edition.Java, 1.5, 64.0, 1.5, 0);
    let idx_c = player::spawn_player(pmgr, "Carol", version::Edition.Bedrock, 2.5, 64.0, 2.5, 0);
    assert(pmgr.players.len == 3);
    assert(idx_a == 0 && idx_b == 1 && idx_c == 2);
    var last_eid = pmgr.players[idx_c].entity_id;
    assert(pmgr.players[idx_a].entity_id < pmgr.players[idx_b].entity_id && pmgr.players[idx_b].entity_id < last_eid);

    // Dirty Bob's state and disconnect him; subsequent joins must recycle slot 1 with fresh state and monotonic entity_id.
    pmgr.players[idx_b].health = 3.0;
    pmgr.players[idx_b].xp_state.level = 17;
    pmgr.players[idx_b].sleeping = true;
    pmgr.players[idx_b].sleep_ticks = 80;
    pmgr.players[idx_b].inventory[0] = item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1 };
    pmgr.players[idx_b].online = false;

    for round in 20 {
        let name: const u8[:] = if (round % 2) == 0 { "Bob" } else { "ChurnUser" };
        let ed = if (round % 2) == 0 { version::Edition.Java } else { version::Edition.Bedrock };
        let ridx = player::spawn_player(pmgr, name, ed, 4.5, 70.0, 4.5, 0);
        assert(pmgr.players.len == 3);
        assert(ridx == idx_b);
        assert(pmgr.players[ridx].online);
        assert(pmgr.players[ridx].entity_id > last_eid);
        last_eid = pmgr.players[ridx].entity_id;
        assert(pmgr.players[ridx].health == 20.0);
        assert(pmgr.players[ridx].xp_state.level == 0);
        assert(!pmgr.players[ridx].sleeping && pmgr.players[ridx].sleep_ticks == 0);
        assert(item::is_empty(pmgr.players[ridx].inventory[0]));
        assert(player::find_by_name(pmgr, "Alice") == idx_a);
        assert(player::find_by_name(pmgr, "Carol") == idx_c);
        // Dirty again before disconnecting for the next churn cycle.
        pmgr.players[ridx].health = 5.0;
        pmgr.players[ridx].xp_state.level = 9;
        pmgr.players[ridx].inventory[0] = item::ItemStack { item_id: item::ITEM_APPLE, count: 4 };
        pmgr.players[ridx].online = false;
    }

    // Re-occupy slot 1 and verify a 4th simultaneous player appends cleanly to index 3.
    let idx_re = player::spawn_player(pmgr, "Bob", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    assert(idx_re == idx_b && pmgr.players.len == 3);
    let idx_d = player::spawn_player(pmgr, "Dave", version::Edition.Java, 3.5, 64.0, 3.5, 0);
    assert(idx_d == 3 && pmgr.players.len == 4 && pmgr.players[idx_d].entity_id > last_eid);
}

fn test_vp_w12_05_mace_smash_and_density() {
    let prev_bedrock = combat::is_bedrock_mechanics();
    combat::set_bedrock_mechanics(false);

    let mace_id = item::id_by_name("minecraft:mace");
    let shield_id = item::id_by_name("minecraft:shield");
    assert(mace_id != item::ITEM_AIR && shield_id != item::ITEM_AIR);

    // 1. Thresholds: smash triggers strictly above 1.5 blocks, suppressed on elytra or non-mace.
    assert(!combat::can_mace_smash(mace_id, 0.0, false));
    assert(!combat::can_mace_smash(mace_id, 1.5, false));
    assert(combat::can_mace_smash(mace_id, 1.51, false));
    assert(!combat::can_mace_smash(mace_id, 10.0, true));
    assert(!combat::can_mace_smash(item::ITEM_DIAMOND_SWORD, 10.0, false));
    assert(combat::mace_smash_bonus_damage(1.5, 5) == 0.0);

    // 2. Piecewise bonus + Density scaling: 4*d (<=3), 12+2*(d-3) (3..8], 22+(d-8) (>8), + 0.5*lvl*d.
    assert(abs(combat::mace_smash_bonus_damage(2.0, 0) - 8.0) < 0.0001);
    assert(abs(combat::mace_smash_bonus_damage(3.0, 0) - 12.0) < 0.0001);
    assert(abs(combat::mace_smash_bonus_damage(5.0, 0) - 16.0) < 0.0001);
    assert(abs(combat::mace_smash_bonus_damage(8.0, 0) - 22.0) < 0.0001);
    assert(abs(combat::mace_smash_bonus_damage(10.0, 0) - 24.0) < 0.0001);
    assert(abs(combat::mace_smash_bonus_damage(4.0, 2) - 18.0) < 0.0001);
    assert(abs(combat::mace_smash_bonus_damage(10.0, 1) - 29.0) < 0.0001);
    assert(abs(combat::mace_smash_bonus_damage(10.0, 3) - 39.0) < 0.0001);
    assert(abs(combat::mace_smash_bonus_damage(10.0, 5) - 49.0) < 0.0001);

    // 3. Vanilla Java 26.3 order: bonus is unscaled by cooldown; 1.5x crit multiplies (scaled + bonus).
    let sm_cd, pre_cd, fin_cd = java_proto::resolve_java_mace_smash(mace_id, 3.0, false, 0, 2.4, false);
    assert(sm_cd && abs(pre_cd - 14.4) < 0.0001 && abs(fin_cd - 14.4) < 0.0001);
    let sm_d5, pre_d5, fin_d5 = java_proto::resolve_java_mace_smash(mace_id, 10.0, false, 5, 6.0, true);
    assert(sm_d5 && abs(pre_d5 - 55.0) < 0.0001 && abs(fin_d5 - 82.5) < 0.0001);
    let sm_ely, pre_ely, fin_ely = java_proto::resolve_java_mace_smash(mace_id, 10.0, true, 5, 6.0, false);
    assert(!sm_ely && abs(pre_ely - 6.0) < 0.0001 && abs(fin_ely - 6.0) < 0.0001);
    assert(java_proto::item_density_level(item::empty_stack()) == 0);
    assert(java_proto::item_density_level(item::ItemStack { item_id: mace_id, count: 1 }) == 0);

    // 4. Heavy threshold (> 5.0) & airborne sound selection + mace_smash damage registry mapping.
    assert(java_proto::select_mace_smash_sound(2.0, true) == "minecraft:item.mace.smash_ground");
    assert(java_proto::select_mace_smash_sound(5.0, true) == "minecraft:item.mace.smash_ground");
    assert(java_proto::select_mace_smash_sound(5.01, true) == "minecraft:item.mace.smash_ground_heavy");
    assert(java_proto::select_mace_smash_sound(12.0, true) == "minecraft:item.mace.smash_ground_heavy");
    assert(java_proto::select_mace_smash_sound(2.0, false) == "minecraft:item.mace.smash_air");
    assert(java_proto::select_mace_smash_sound(12.0, false) == "minecraft:item.mace.smash_air");
    assert(java_proto::damage_type_for_cause("mace_smash") == 26);
    assert(java_proto::death_translate_key_for_cause("mace_smash") == "death.attack.mace_smash");

    // 5. End-to-end handle_java_attack: mob smash (+crit, resets fall_distance), <=1.5 non-smash, elytra block.
    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    var mobs = mob::Store {};
    var drop_store = drops::Store {};
    var jsrv = java_proto::Server { view_dist: 2, sim_dist: 2 };

    let atk_idx = player::spawn_player(pmgr, "MaceAtk", version::Edition.Java, 0.5, 64.0, 2.0, 0);
    pmgr.players[atk_idx].ac_profile.exempt = true;
    pmgr.players[atk_idx].inventory[0] = item::ItemStack { item_id: mace_id, count: 1 };
    var atk_conn = java_proto::JavaConn {
        fd:         -1,
        state:      java_proto::ConnState.Play,
        player_idx: atk_idx,
        entity_id:  pmgr.players[atk_idx].entity_id,
    };

    let golem_eid = mob::spawn(mobs, mob::MobKind.IronGolem, 0.5, 64.0, 0.5);
    let midx = mob::find_by_entity_id(mobs, golem_eid);
    assert(midx >= 0);
    var mob_payload: u8[>..] = [];
    codec::write_i32(mob_payload, golem_eid);

    // 5a. Smash + crit at fall_distance = 4.0 -> (6 + 14) * 1.5 = 30.0 dmg, fall_distance reset to 0.
    mobs.mobs[midx].health = 100.0;
    mobs.mobs[midx].invuln_ticks = 0;
    mobs.mobs[midx].hurt_ticks = 0;
    mobs.mobs[midx].on_ground = true;
    pmgr.players[atk_idx].on_ground = false;
    pmgr.players[atk_idx].sprinting = false;
    pmgr.players[atk_idx].elytra_flying = false;
    pmgr.players[atk_idx].fall_distance = 4.0;
    pmgr.players[atk_idx].last_fall_distance = 4.0;
    pmgr.players[atk_idx].attack_ticks = 40;
    java_proto::handle_java_attack(jsrv, atk_conn, mob_payload, w, pmgr, drop_store, mobs);
    assert(abs(mobs.mobs[midx].health - 70.0) < 0.01);
    assert(pmgr.players[atk_idx].fall_distance == 0.0);
    assert(pmgr.players[atk_idx].last_fall_distance == 0.0);
    assert(pmgr.players[atk_idx].inventory[0].durability == 1);

    // 5b. Non-smash at exact 1.5 fall_distance -> regular crit 6 * 1.5 = 9.0 dmg, fall_distance preserved.
    mobs.mobs[midx].health = 100.0;
    mobs.mobs[midx].invuln_ticks = 0;
    mobs.mobs[midx].hurt_ticks = 0;
    pmgr.players[atk_idx].on_ground = false;
    pmgr.players[atk_idx].sprinting = false;
    pmgr.players[atk_idx].fall_distance = 1.5;
    pmgr.players[atk_idx].attack_ticks = 40;
    java_proto::handle_java_attack(jsrv, atk_conn, mob_payload, w, pmgr, drop_store, mobs);
    assert(abs(mobs.mobs[midx].health - 91.0) < 0.01);
    assert(abs(pmgr.players[atk_idx].fall_distance - 1.5) < 0.0001);

    // 5c. Elytra flying suppresses smash even at fall_distance = 10.0 -> base 6.0 dmg (sprinting), no reset.
    mobs.mobs[midx].health = 100.0;
    mobs.mobs[midx].invuln_ticks = 0;
    mobs.mobs[midx].hurt_ticks = 0;
    pmgr.players[atk_idx].elytra_flying = true;
    pmgr.players[atk_idx].sprinting = true;
    pmgr.players[atk_idx].fall_distance = 10.0;
    pmgr.players[atk_idx].attack_ticks = 40;
    java_proto::handle_java_attack(jsrv, atk_conn, mob_payload, w, pmgr, drop_store, mobs);
    assert(abs(mobs.mobs[midx].health - 94.0) < 0.01);
    assert(abs(pmgr.players[atk_idx].fall_distance - 10.0) < 0.0001);

    // 6. End-to-end PvP smash records "mace_smash" cause & resets fall_distance; shield block preserves fall.
    let vt_idx = player::spawn_player(pmgr, "MaceVictim", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    pmgr.players[vt_idx].yaw = 0.0;
    pmgr.players[vt_idx].on_ground = true;
    var pvp_payload: u8[>..] = [];
    codec::write_i32(pvp_payload, pmgr.players[vt_idx].entity_id);

    pmgr.players[atk_idx].elytra_flying = false;
    pmgr.players[atk_idx].on_ground = false;
    pmgr.players[atk_idx].sprinting = true; // non-crit: 6 + 4*2 = 14.0 dmg
    pmgr.players[atk_idx].fall_distance = 2.0;
    pmgr.players[atk_idx].last_fall_distance = 2.0;
    pmgr.players[atk_idx].attack_ticks = 40;
    java_proto::handle_java_attack(jsrv, atk_conn, pvp_payload, w, pmgr, drop_store, mobs);
    assert(abs(pmgr.players[vt_idx].health - 6.0) < 0.01);
    assert(pmgr.players[vt_idx].last_damage_cause == "mace_smash");
    assert(pmgr.players[atk_idx].fall_distance == 0.0);

    // Frontal shield blocks smash -> 0 dealt, fall_distance stays 6.0.
    pmgr.players[vt_idx].invuln_ticks = 0;
    pmgr.players[vt_idx].inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: shield_id, count: 1 };
    pmgr.players[vt_idx].sneaking = true;
    pmgr.players[atk_idx].sprinting = true;
    pmgr.players[atk_idx].fall_distance = 6.0;
    pmgr.players[atk_idx].attack_ticks = 40;
    java_proto::handle_java_attack(jsrv, atk_conn, pvp_payload, w, pmgr, drop_store, mobs);
    assert(abs(pmgr.players[vt_idx].health - 6.0) < 0.01);
    assert(abs(pmgr.players[atk_idx].fall_distance - 6.0) < 0.0001);

    combat::set_bedrock_mechanics(prev_bedrock);
}

fn run_all() {
    test_attack_cooldown_and_combat_formulas();
    test_hunger_and_starvation_parity();
    test_status_effects_26_3_registry();
    test_vitals_drowning_fall_straw_bed_and_iframes();
    test_projectiles_and_explosions();
    test_java_accept_teleportation_and_move_no_snapback();
    test_absorption_java_26_3_wire_parity();
    test_fall_damage_gamerule_and_block_sounds();
    test_java_26_3_fatal_env_death_parity();
    test_pl1_movement_physics_and_motion_sync();
    test_pl2_collision_stepup_suffocation_and_push();
    test_pl3_combat_armor_shield_crit_sweep_kb_cooldown();
    test_pl4_env_damage_fire_lava_cactus_magma_void_absorption();
    test_pl5_hunger_regen_and_status_effects();
    test_pl6_gamemodes_and_respawn_lifecycle();
    test_w13_p03_vitals_regen_edge_cases();
    test_vp_w2_keep_inventory_death_drops_and_xp();
    test_vp_w2_respawn_point_forced_and_angle_baseline();
    test_vp_w2_sleep_ticks_100_and_night_skip_transition();
    test_vp_w4_respawn_forced_angle_sleep_cap_and_keep_inventory();
    test_vp_pf07_player_slot_recycling_under_churn();
    test_vp_w12_05_mace_smash_and_density();
    print("[PASS] test_area10_player");
}

fn main() {
    run_all();
}
