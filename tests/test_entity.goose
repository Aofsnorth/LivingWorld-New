// Entity tests: spatial negative-coord regression + player push, O(N log N) A* pathfinding
// + smoothing + nav profiles, all 24 Go mob species + AI goals + ranged queue + sounds + despawn,
// 7 projectile kinds + 4-substep AABB + explosion ray-exposure/knockback, 20 status effects +
// RFC 1321 MD5 offline UUID + 46-slot inventory + can_crit + tick_environment + JSON persistence + quarantine.
namespace test_entity;

import std;
import os;
import math;
import lw.core.version;
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.combat;
import lw.gameplay.container;
import lw.world.world;
import lw.world.hunger;
import lw.command.state.gamerule;
import lw.entity.player;
import lw.entity.player.persistence;
import lw.entity.pathfind;
import lw.entity.spatial;
import lw.entity.sound;
import lw.entity.mob;
import lw.entity.combat_sim;
import lw.entity.drops;
import lw.entity.vehicle.minecart;

fn run_all() {
    test_player_lifecycle_and_md5_uuid();
    test_all_20_status_effects();
    test_w13_p10_status_effect_parity();
    test_w13b_09_effect_opts_and_potions();
    test_absorption_lifecycle_and_damage();
    test_vitals_regen_starvation_and_effects_edge_cases();
    test_player_crit_environment_and_death_messages();
    test_java_drowning_recovery();
    test_java_interrupted_fire_contact();
    test_java_resistant_fire_contact();
    test_player_persistence_json_and_quarantine();
    test_spatial_negative_coords_and_player_push();
    test_astar_pathfinding_smoothing_and_profiles();
    test_all_24_mob_species_and_sounds();
    test_mob_ai_goals_ranged_and_behaviors();
    test_projectiles_7_kinds_and_explosions();
    test_java_26_3_projectile_and_explosion_parity();
    test_minecart_rail_placement_physics_mount_and_break();
    test_entity_cramming_threshold_and_damage();
    test_entity_pose_hitbox_and_eye_height();
    print("[PASS] test_entity");
}

fn test_vitals_regen_starvation_and_effects_edge_cases() {
    let prev_bedrock = combat::is_bedrock_mechanics();
    combat::set_bedrock_mechanics(false);

    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "VitalsCoreBot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];

    // Java fast regen vs Bedrock 80-tick regen + naturalRegeneration gamerule
    p.health = 16.0;
    p.hunger_state = hunger::HungerState { food: 20, saturation: 8.0, exhaustion: 0.0 };
    for _ in 10 { player::tick_all_with_rules(pmgr, 2, false); }
    assert(abs(p.health - 16.0) < 0.001);
    for _ in 10 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 17.0) < 0.001 && abs(p.hunger_state.exhaustion - 6.0) < 0.001);

    combat::set_bedrock_mechanics(true);
    p.health = 16.0;
    p.hunger_state = hunger::HungerState { food: 20, saturation: 8.0, exhaustion: 0.0 };
    for _ in 10 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 16.0) < 0.001);
    for _ in 70 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 17.0) < 0.001 && abs(p.hunger_state.exhaustion - 3.0) < 0.001);
    combat::set_bedrock_mechanics(false);

    // ICR-W13-P03-01: Exhaustion threshold (> 4.0 Java vs >= 4.0 Bedrock), Hard 80-tick starvation, Peaceful cadence
    var j_ex = hunger::HungerState { food: 20, saturation: 1.0, exhaustion: 4.0 };
    assert(!hunger::tick(j_ex, 20.0, 20.0, 2).changed && abs(j_ex.saturation - 1.0) < 0.001);
    hunger::add_exhaustion(j_ex, 0.01);
    assert(hunger::tick(j_ex, 20.0, 20.0, 2).changed && abs(j_ex.saturation) < 0.001);

    var b_ex = hunger::HungerState { food: 20, saturation: 1.0, exhaustion: 4.0 };
    assert(hunger::tick_with_mode(b_ex, 20.0, 20.0, 2, true).changed && abs(b_ex.saturation) < 0.001);

    var hard_hs = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    var hard_50: f32 = 0.0;
    for _ in 50 { hard_50 += hunger::tick(hard_hs, 2.0, 20.0, 3).health_delta; }
    assert(hard_50 == 0.0);
    var hard_30: f32 = 0.0;
    for _ in 30 { hard_30 += hunger::tick(hard_hs, 2.0, 20.0, 3).health_delta; }
    assert(abs(hard_30 + 1.0) < 0.001);

    var peace_hs = hunger::HungerState { food: 18, saturation: 0.0, exhaustion: 0.0 };
    for _ in 9 { assert(!hunger::tick_with_rules(peace_hs, 16.0, 20.0, 0, false, true).changed); }
    let p10 = hunger::tick_with_rules(peace_hs, 16.0, 20.0, 0, false, true);
    assert(p10.changed && peace_hs.food == 19 && p10.health_delta == 0.0);
    for _ in 9 { let _ = hunger::tick_with_rules(peace_hs, 16.0, 20.0, 0, false, true); }
    let p20 = hunger::tick_with_rules(peace_hs, 16.0, 20.0, 0, false, true);
    assert(p20.changed && peace_hs.food == 20 && abs(p20.health_delta - 1.0) < 0.001 && peace_hs.tick_timer == 0);
    // Timer resets when food is full and health is full or natural_regeneration is disabled
    peace_hs.tick_timer = 15;
    let _ = hunger::tick_with_rules(peace_hs, 16.0, 20.0, 0, false, false);
    assert(peace_hs.tick_timer == 0);

    // Starvation bypasses Resistance (DamageTypeTags.BYPASSES_RESISTANCE, BH-R1-175), sets hurt/invuln/meta_dirty
    p.health = 10.0;
    p.invuln_ticks = 0;
    p.pending_hurt = false;
    p.meta_dirty = false;
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 1, 200));
    p.hunger_state = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0 };
    for _ in 80 { player::tick_all_with_rules(pmgr, 2, true); }
    assert(abs(p.health - 9.0) < 0.001 && p.meta_dirty && p.pending_hurt && p.invuln_ticks == combat::INVULN_TICKS);
    player::clear_effects(p);

    // Poison & Wither respect Resistance and I-frames
    p.health = 10.0;
    p.invuln_ticks = 0;
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 1, 200));
    assert(player::apply_effect(p, player::EFFECT_POISON, 0, 25));
    player::tick_all_with_rules(pmgr, 2, false);
    assert(abs(p.health - 9.4) < 0.001 && p.invuln_ticks == combat::INVULN_TICKS);
    player::clear_effects(p);

    p.health = 10.0;
    p.invuln_ticks = 0;
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 1, 200));
    assert(player::apply_effect(p, player::EFFECT_WITHER, 0, 40));
    player::tick_all_with_rules(pmgr, 2, false);
    assert(abs(p.health - 9.4) < 0.001 && p.invuln_ticks == combat::INVULN_TICKS);
    player::clear_effects(p);

    // Exhaustion guards (flying/offline) and Blindness/low-food sprint cancel
    p.hunger_state = hunger::HungerState { food: 20, saturation: 5.0, exhaustion: 0.0 };
    p.sprinting = true;
    p.flying = true;
    player::exhaust_player_move(p, 10.0);
    player::exhaust_player_jump(p);
    assert(abs(p.hunger_state.exhaustion) < 0.001);
    p.flying = false;
    p.meta_dirty = false;
    p.hunger_state.food = 6;
    player::tick_all_with_rules(pmgr, 2, false);
    assert(!p.sprinting && p.meta_dirty);

    combat::set_bedrock_mechanics(prev_bedrock);
}

fn test_java_drowning_recovery() {
    var w = world::World { seed: 42 };
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "DrowningRecovery", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];
    world::set_block(w, 0, 64, 0, blocks::WATER);
    world::set_block(w, 0, 65, 0, blocks::WATER);
    for i in 319 {
        let env = player::tick_player_environment(p, w);
        assert(env.damage == 0.0 && !env.drowning_only);
        assert(p.air_supply == 299 - i as i16);
    }
    let hit = player::tick_player_environment(p, w);
    assert(hit.drowning_only && !hit.died && hit.damage == 2.0);
    assert(p.air_supply == 0 && p.health == 18.0);

    // ICR-W13-P03-02: drowning_damage gamerule mirrored to world::World blocks drowning damage while preserving air ticks
    var gr = command::GameRules {};
    assert(command::gamerule_set_bool(gr, 10, false));
    command::sync_gamerule_to_world(gr, w, 10);
    assert(!w.drowning_damage);
    for _ in 20 {
        let env_nodmg = player::tick_player_environment(p, w);
        assert(env_nodmg.damage == 0.0 && !env_nodmg.drowning_only);
    }
    assert(p.air_supply == 0 && p.health == 18.0);
    assert(command::gamerule_set_bool(gr, 10, true));
    command::sync_gamerule_to_world(gr, w, 10);
    assert(w.drowning_damage);

    for _ in 4 { let _ = player::tick_player_environment(p, w); }
    assert(p.air_supply == -4);
    world::set_block(w, 0, 64, 0, blocks::AIR);
    world::set_block(w, 0, 65, 0, blocks::AIR);
    let _ = player::tick_player_environment(p, w);
    assert(p.air_supply == 0 && p.breathing);
    for i in 75 {
        let env = player::tick_player_environment(p, w);
        assert(env.damage == 0.0 && p.health == 18.0);
        assert(p.air_supply == (i + 1) as i16 * 4);
    }
    let _ = player::tick_player_environment(p, w);
    assert(p.air_supply == 300);
}

fn test_java_interrupted_fire_contact() {
    var w = world::World { seed: 42 };
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "InterruptedFire", version::Edition.Java, 0.5, 100.0, 0.5, 0);
    let p .= pmgr.players[idx];
    let fire = blocks::id_by_name("minecraft:fire");
    assert(fire != blocks::AIR);
    world::set_block(w, 0, 99, 0, blocks::id_by_name("minecraft:netherrack"));
    world::set_block(w, 0, 100, 0, fire);
    for i in 8 {
        let _ = player::tick_player_environment(p, w);
        assert(p.fire_ticks == -19 + i && !p.on_fire);
    }
    world::set_block(w, 0, 100, 0, blocks::AIR);
    let _ = player::tick_player_environment(p, w);
    assert(p.fire_ticks == -20 && !p.on_fire);
    world::set_block(w, 0, 100, 0, fire);
    for i in 19 {
        let _ = player::tick_player_environment(p, w);
        assert(p.fire_ticks == -19 + i && !p.on_fire);
    }
    let _ = player::tick_player_environment(p, w);
    assert(p.fire_ticks == 160 && p.on_fire);
    // Vanilla's level RNG can extend the positive timer by zero or one
    // after the decrement. This is not a fixed 160/161 sequence.
    var saw_extension = false;
    for _ in 32 {
        let previous = p.fire_ticks;
        let _ = player::tick_player_environment(p, w);
        assert(p.fire_ticks == previous || p.fire_ticks == previous + 1);
        if p.fire_ticks > previous { saw_extension = true; }
    }
    assert(saw_extension);
    world::set_block(w, 0, 100, 0, blocks::AIR);
    let previous = p.fire_ticks;
    let _ = player::tick_player_environment(p, w);
    assert(p.on_fire && p.fire_ticks == previous - 1);
}

fn test_java_resistant_fire_contact() {
    var w = world::World { seed: 42 };
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "ResistantFire", version::Edition.Java, 0.5, 100.0, 0.5, 0);
    let p .= pmgr.players[idx];
    assert(player::apply_effect(p, player::EFFECT_FIRE_RESISTANCE, 0, 1200));
    world::set_block(w, 0, 99, 0, blocks::id_by_name("minecraft:netherrack"));
    world::set_block(w, 0, 100, 0, blocks::id_by_name("minecraft:fire"));
    for i in 19 {
        let env = player::tick_player_environment(p, w);
        assert(env.damage == 0.0 && p.health == 20.0);
        assert(p.fire_ticks == -19 + i && !p.on_fire);
    }
    let env = player::tick_player_environment(p, w);
    assert(env.damage == 0.0 && p.health == 20.0 && p.fire_ticks == 160 && p.on_fire);
    world::set_block(w, 0, 100, 0, blocks::AIR);
    for i in 30 {
        let residual = player::tick_player_environment(p, w);
        assert(residual.damage == 0.0 && p.health == 20.0 && p.on_fire && p.fire_ticks == 159 - i);
    }
    world::set_block(w, 0, 100, 0, blocks::WATER);
    let _ = player::tick_player_environment(p, w);
    assert(!p.on_fire && p.fire_ticks == -20 && p.health == 20.0);
}

fn hex_of_16(bytes: const u8[16], out: u8[>..]&) {
    let h = "0123456789abcdef";
    for i in 16 {
        out.push(h[(bytes[i] >> 4) & 0x0F]);
        out.push(h[bytes[i] & 0x0F]);
    }
}

fn test_player_lifecycle_and_md5_uuid() {
    // Verify RFC 1321 MD5 test vectors
    var md5_empty: u8[>..] = [];
    hex_of_16(player::md5(""), md5_empty);
    assert(md5_empty == "d41d8cd98f00b204e9800998ecf8427e");

    var md5_abc: u8[>..] = [];
    hex_of_16(player::md5("abc"), md5_abc);
    assert(md5_abc == "900150983cd24fb0d6963f7d28e17f72");

    // Verify exact Minecraft offline UUID v3 vectors ("OfflinePlayer:<name>")
    var steve_uuid: u8[>..] = [];
    player::format_uuid(player::offline_uuid("Steve"), steve_uuid);
    assert(steve_uuid == "5627dd98-e6be-3c21-b8a8-e92344183641");

    var notch_uuid: u8[>..] = [];
    player::format_uuid(player::offline_uuid("Notch"), notch_uuid);
    assert(notch_uuid == "b50ad385-829d-3141-a216-7e7d7539ba7f");

    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    assert(player::online_count(pmgr) == 1);
    assert(player::find_by_name(pmgr, "Steve") == idx);
    var spawned_uuid: u8[>..] = [];
    player::format_uuid(pmgr.players[idx].uuid, spawned_uuid);
    assert(spawned_uuid == "5627dd98-e6be-3c21-b8a8-e92344183641");

    // 46-slot inventory layout, armor defense/toughness, offhand, and wearing_gold()
    assert(pmgr.players[idx].inventory.len == 46);
    assert(player::give_item(pmgr.players[idx], item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 32 }));
    assert(pmgr.players[idx].inventory[0].count == 32);
    pmgr.players[idx].inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: item::ITEM_TORCH, count: 16 };
    assert(player::offhand_item(pmgr.players[idx]).item_id == item::ITEM_TORCH);

    pmgr.players[idx].inventory[player::SLOT_CHESTPLATE] = item::ItemStack { item_id: item::ITEM_DIAMOND_CHESTPLATE, count: 1 };
    let pts, tough = player::armor_totals(pmgr.players[idx]);
    assert(pts == 8.0 && tough == 2.0);
    assert(player::armor_defense(pmgr.players[idx]) == 8.0);
    assert(player::armor_toughness(pmgr.players[idx]) == 2.0);
    assert(!player::wearing_gold(pmgr.players[idx]));

    // Non-gold legacy IDs (770/314 collide with corals/flowers in 26.3) must NOT count as gold armor
    pmgr.players[idx].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: 770, count: 1 };
    assert(!player::wearing_gold(pmgr.players[idx]));
    assert(player::armor_defense(pmgr.players[idx]) == 8.0);
    pmgr.players[idx].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: 314, count: 1 };
    assert(!player::wearing_gold(pmgr.players[idx]));
    assert(player::armor_defense(pmgr.players[idx]) == 8.0);

    // Canonical Java 26.3 golden helmet (1088) counts as gold armor and adds 2.0 defense
    pmgr.players[idx].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: player::ITEM_GOLD_HELMET, count: 1 };
    assert(player::wearing_gold(pmgr.players[idx]));
    assert(player::armor_defense(pmgr.players[idx]) == 10.0);

    // Fall damage (fall 8 blocks -> 5 damage)
    let _ = player::update_movement(pmgr.players[idx], 0.0, 56.0, 0.0, false);
    let fdmg = player::update_movement(pmgr.players[idx], 0.0, 56.0, 0.0, true);
    assert(fdmg == 5.0 && pmgr.players[idx].health == 15.0);

    // Invulnerability frame blocks immediate second hit
    let blocked = player::apply_damage(pmgr.players[idx], 5.0, false, true);
    assert(blocked == 0.0);

    // Respawn restores health, air, fire, effects
    pmgr.players[idx].alive = false;
    player::respawn(pmgr.players[idx], 0.0, 64.0, 0.0);
    assert(pmgr.players[idx].alive && pmgr.players[idx].health == 20.0 && pmgr.players[idx].air_supply == 300);
}

fn test_all_20_status_effects() {
    // Verify all 20 canonical Go status effect names resolve to IDs 1..20
    let names: const u8[:][20] = [
        "speed", "slowness", "haste", "mining_fatigue", "strength",
        "instant_health", "instant_damage", "jump_boost", "nausea", "regeneration",
        "resistance", "fire_resistance", "water_breathing", "invisibility", "blindness",
        "night_vision", "hunger", "weakness", "poison", "wither",
    ];
    for i in 20 {
        let eid = player::effect_id_by_name(names[i]);
        assert(eid == (i + 1) as u8);
        assert(player::effect_name_by_id(eid) == names[i]);
    }

    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "EffectTester", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    pmgr.players[idx].hunger_state.food = 10;
    pmgr.players[idx].hunger_state.saturation = 0.0;
    pmgr.players[idx].health = 10.0;

    // Stat modifiers: Speed/Slowness, Haste/MiningFatigue, Strength/Weakness, JumpBoost
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_SPEED, 1, 200));
    assert(player::movement_speed_multiplier(pmgr.players[idx]) > 1.39);
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_SLOWNESS, 0, 200));
    assert(player::movement_speed_multiplier(pmgr.players[idx]) < 1.3);

    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_HASTE, 0, 200));
    assert(player::mining_speed_multiplier(pmgr.players[idx]) > 1.19);
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_MINING_FATIGUE, 0, 200));
    assert(player::mining_speed_multiplier(pmgr.players[idx]) < 0.5);

    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_STRENGTH, 1, 200));
    assert(player::melee_damage_modifier(pmgr.players[idx]) == 6.0);
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_WEAKNESS, 0, 200));
    assert(player::melee_damage_modifier(pmgr.players[idx]) == 2.0);

    // JumpBoost reduces fall damage by (amp+1) blocks
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_JUMP_BOOST, 1, 200));
    let _ = player::update_movement(pmgr.players[idx], 0.0, 59.0, 0.0, false); // 5 block fall
    let jump_fall = player::update_movement(pmgr.players[idx], 0.0, 59.0, 0.0, true); // 5 - 2 = 3.0 -> 0 dmg!
    assert(jump_fall == 0.0);

    // Instant Health & Instant Damage resolve immediately without staying in bag
    player::clear_effects(pmgr.players[idx]);
    pmgr.players[idx].health = 10.0;
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_INSTANT_HEALTH, 0, 1));
    assert(pmgr.players[idx].health == 14.0 && pmgr.players[idx].effects.len == 0);
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_INSTANT_DAMAGE, 0, 1));
    assert(pmgr.players[idx].health == 8.0 && pmgr.players[idx].effects.len == 0);

    // A Java command grant waits until the next simulation tick, while direct
    // potion application above retains its existing immediate semantics.
    pmgr.players[idx].health = 14.0;
    assert(player::queue_command_instant_health(pmgr.players[idx], 0, 1));
    assert(pmgr.players[idx].health == 14.0);
    let grant = player::prepare_command_instant_health_tick(pmgr.players[idx], true);
    assert(grant.add && !grant.apply && grant.duration_ticks == 1);
    assert(pmgr.players[idx].health == 14.0);
    let step = player::prepare_command_instant_health_tick(pmgr.players[idx], true);
    assert(step.start_particles && step.apply && !step.add);
    let outcome = player::tick_command_instant_health(pmgr.players[idx]);
    assert(outcome.health_changed && outcome.expired);
    assert(pmgr.players[idx].health == 18.0);
    let clear = player::prepare_command_instant_health_tick(pmgr.players[idx], true);
    assert(clear.publish_health && clear.clear_particles && !clear.apply);
    let idle = player::prepare_command_instant_health_tick(pmgr.players[idx], true);
    assert(!idle.add && !idle.apply && !idle.clear_particles && !idle.publish_health);
    pmgr.players[idx].command_instant_health = player::InstantHealState {};

    // Regeneration heals +1 HP every 50 ticks (amp 0)
    pmgr.players[idx].health = 10.0;
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_REGEN, 0, 100));
    for _ in 100 { player::tick_all(pmgr, 2); }
    assert(pmgr.players[idx].health == 12.0 && pmgr.players[idx].effects.len == 0);

    // Hunger adds exhaustion each tick
    pmgr.players[idx].hunger_state.exhaustion = 0.0;
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_HUNGER, 1, 20)); // 0.01/tick * 20 = 0.20
    for _ in 20 { player::tick_all(pmgr, 2); }
    assert(pmgr.players[idx].hunger_state.exhaustion > 0.19);

    // Poison damages down to 1.0 HP floor and never kills
    pmgr.players[idx].health = 3.0;
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_POISON, 1, 100));
    for _ in 100 { player::tick_all(pmgr, 2); }
    assert(pmgr.players[idx].alive && pmgr.players[idx].health == 1.0);

    // Wither CAN kill down to 0.0 HP and records "wither" death message
    pmgr.players[idx].health = 2.0;
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_WITHER, 1, 100));
    for _ in 100 { player::tick_all(pmgr, 2); }
    assert(!pmgr.players[idx].alive && pmgr.players[idx].health == 0.0);
    assert(pmgr.players[idx].pending_death_msg == "EffectTester withered away");
}

fn test_absorption_lifecycle_and_damage() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "AbsorbTester", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let p .= pmgr.players[idx];
    p.health = 18.0;

    // 1. Grant Absorption I (amp=0, 30s = 600 ticks): 4.0 shield HP, max_absorption = 4.0
    assert(player::apply_effect(p, player::EFFECT_ABSORPTION, 0, 600));
    assert(player::has_effect(p, player::EFFECT_ABSORPTION));
    assert(abs((p.absorption as f64) - 4.0) < 0.001);
    assert(abs((p.max_absorption as f64) - 4.0) < 0.001);

    // 2. Fully absorbed hit (2.0 dmg): shield 4.0 -> 2.0, normal HP unchanged (18.0)
    let dealt1 = player::apply_damage(p, 2.0, false, true);
    assert(abs(dealt1 - 2.0) < 0.001);
    assert(abs((p.absorption as f64) - 2.0) < 0.001);
    assert(abs((p.health as f64) - 18.0) < 0.001);
    assert(p.last_damage_absorbed_only);
    assert(player::has_effect(p, player::EFFECT_ABSORPTION));

    // 3. Depleting hit (4.0 dmg): shield 2.0 -> 0.0, remaining 2.0 reduces normal HP 18.0 -> 16.0,
    //    and EFFECT_ABSORPTION is automatically removed on depletion.
    p.invuln_ticks = 0;
    let dealt2 = player::apply_damage(p, 4.0, false, true);
    assert(abs(dealt2 - 4.0) < 0.001);
    assert(p.absorption == 0.0);
    assert(p.max_absorption == 0.0);
    assert(abs((p.health as f64) - 16.0) < 0.001);
    assert(!p.last_damage_absorbed_only);
    assert(!player::has_effect(p, player::EFFECT_ABSORPTION));

    // 4. Environmental damage also deducts shield HP before normal HP
    assert(player::apply_effect(p, player::EFFECT_ABSORPTION, 0, 600));
    let died = player::apply_env_damage(p, 2.0, "cactus", false);
    assert(!died);
    assert(abs((p.absorption as f64) - 2.0) < 0.001);
    assert(abs((p.health as f64) - 16.0) < 0.001);
    assert(p.last_damage_absorbed_only);

    // 5. Explicit remove_effect clears shield HP and max_absorption
    assert(player::remove_effect(p, player::EFFECT_ABSORPTION));
    assert(p.absorption == 0.0 && p.max_absorption == 0.0);

    // 6. Absorption II (amp=1, 20 ticks): 8.0 shield HP, expires cleanly after 20 ticks
    assert(player::apply_effect(p, player::EFFECT_ABSORPTION, 1, 20));
    assert(abs((p.absorption as f64) - 8.0) < 0.001);
    assert(abs((p.max_absorption as f64) - 8.0) < 0.001);
    for _ in 20 { player::tick_all(pmgr, 2); }
    assert(!player::has_effect(p, player::EFFECT_ABSORPTION));
    assert(p.absorption == 0.0 && p.max_absorption == 0.0);

    // 7. clear_effects and respawn clear absorption state
    assert(player::apply_effect(p, player::EFFECT_ABSORPTION, 0, 100));
    player::clear_effects(p);
    assert(p.absorption == 0.0 && p.max_absorption == 0.0);
    assert(player::apply_effect(p, player::EFFECT_ABSORPTION, 0, 100));
    player::respawn(p, 0.0, 64.0, 0.0);
    assert(p.absorption == 0.0 && p.max_absorption == 0.0 && !p.last_damage_absorbed_only);
}

fn test_player_crit_environment_and_death_messages() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "Alex", version::Edition.Java, 4.0, 6.0, 4.0, 0);

    // Crit check: falling airborne is valid, 150ms landing grace is valid, >150ms expires, blindness/sprint/water block it
    let t0: i64 = 1000000000;
    let _ = player::update_movement_at_ns(pmgr.players[idx], 4.0, 5.5, 4.0, false, t0);
    assert(player::can_crit_at_ns(pmgr.players[idx], w, t0));

    // Blindness blocks crit
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_BLINDNESS, 0, 100));
    assert(!player::can_crit_at_ns(pmgr.players[idx], w, t0));
    let _ = player::remove_effect(pmgr.players[idx], player::EFFECT_BLINDNESS);
    assert(player::can_crit_at_ns(pmgr.players[idx], w, t0));

    // Land at t0 + 10ms: within 150ms grace -> still valid, at +200ms -> expired
    let _ = player::update_movement_at_ns(pmgr.players[idx], 4.0, 5.0, 4.0, true, t0 + 10000000);
    assert(player::can_crit_at_ns(pmgr.players[idx], w, t0 + 100000000));
    assert(!player::can_crit_at_ns(pmgr.players[idx], w, t0 + 200000000));
    assert(player::consume_crit_at_ns(pmgr.players[idx], w, t0 + 100000000));
    assert(!player::can_crit_at_ns(pmgr.players[idx], w, t0 + 100000000)); // consumed!

    // Water environment: swimming + drowning + water breathing
    world::set_block(w, 10, 4, 10, blocks::WATER);
    world::set_block(w, 10, 5, 10, blocks::WATER);
    pmgr.players[idx].x = 10.5;
    pmgr.players[idx].y = 4.0;
    pmgr.players[idx].z = 10.5;
    pmgr.players[idx].sprinting = true;
    let _ = player::tick_player_environment(pmgr.players[idx], w);
    assert(pmgr.players[idx].swimming && !pmgr.players[idx].breathing && pmgr.players[idx].air_supply == 299);

    // Drain air to trigger drowning damage
    pmgr.players[idx].sprinting = false;
    pmgr.players[idx].swimming = false;
    pmgr.players[idx].air_supply = -19;
    let hp_before = pmgr.players[idx].health;
    let drown_out = player::tick_player_environment(pmgr.players[idx], w);
    assert(drown_out.damage == 2.0 && pmgr.players[idx].health == hp_before - 2.0);

    // Water Breathing prevents air loss
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_WATER_BREATHING, 0, 100));
    pmgr.players[idx].air_supply = 100;
    let _ = player::tick_player_environment(pmgr.players[idx], w);
    assert(pmgr.players[idx].breathing && pmgr.players[idx].air_supply == 104);

    // Lava ignites and damages; Fire Resistance protects; Water extinguishes fire
    world::set_block(w, 14, 4, 14, blocks::LAVA);
    pmgr.players[idx].x = 14.5;
    pmgr.players[idx].y = 4.0;
    pmgr.players[idx].z = 14.5;
    pmgr.players[idx].invuln_ticks = 0;
    let hp_lava = pmgr.players[idx].health;
    let lava_out = player::tick_player_environment(pmgr.players[idx], w);
    assert(lava_out.damage == 4.0 && pmgr.players[idx].on_fire && pmgr.players[idx].fire_ticks == 300);
    assert(pmgr.players[idx].health == hp_lava - 4.0);
    for _ in 9 {
        if pmgr.players[idx].invuln_ticks > 0 { pmgr.players[idx].invuln_ticks--; }
        let no_hit = player::tick_player_environment(pmgr.players[idx], w);
        assert(no_hit.damage == 0.0);
    }
    if pmgr.players[idx].invuln_ticks > 0 { pmgr.players[idx].invuln_ticks--; }
    let next_lava = player::tick_player_environment(pmgr.players[idx], w);
    assert(next_lava.damage == 4.0 && pmgr.players[idx].health == hp_lava - 8.0);

    // Move into water -> fire extinguished immediately
    pmgr.players[idx].x = 10.5;
    pmgr.players[idx].z = 10.5;
    let water_out = player::tick_player_environment(pmgr.players[idx], w);
    assert(water_out.fire_extinguished && !pmgr.players[idx].on_fire && pmgr.players[idx].fire_ticks == -20);

    // Fire Resistance prevents lava damage
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_FIRE_RESISTANCE, 0, 200));
    pmgr.players[idx].x = 14.5;
    pmgr.players[idx].z = 14.5;
    let fr_out = player::tick_player_environment(pmgr.players[idx], w);
    assert(fr_out.damage == 0.0 && !pmgr.players[idx].on_fire);

    // Flowing lava (level=2) also damages & ignites, and flowing water (level=3) extinguishes fire
    let _ = player::remove_effect(pmgr.players[idx], player::EFFECT_FIRE_RESISTANCE);
    let flow_lava = blocks::id_by_state_str("minecraft:lava[level=2]");
    let flow_water = blocks::id_by_state_str("minecraft:water[level=3]");
    if flow_lava >= 0 && flow_water >= 0 {
        world::set_block(w, 16, 4, 16, flow_lava as u16);
        world::set_block(w, 18, 4, 16, flow_water as u16);
        pmgr.players[idx].x = 16.5;
        pmgr.players[idx].y = 4.0;
        pmgr.players[idx].z = 16.5;
        pmgr.players[idx].lava_tick_cooldown = 0;
        pmgr.players[idx].invuln_ticks = 0;
        let fl_out = player::tick_player_environment(pmgr.players[idx], w);
        assert(fl_out.damage == 4.0 && pmgr.players[idx].on_fire);
        pmgr.players[idx].x = 18.5;
        let flow_water_out = player::tick_player_environment(pmgr.players[idx], w);
        assert(flow_water_out.fire_extinguished && !pmgr.players[idx].on_fire && pmgr.players[idx].fire_ticks == -20);
    }

    // 1-block-deep water over solid stone must cancel fall damage completely (even when landing on_ground=true)
    world::set_block(w, 20, 4, 20, blocks::STONE);
    world::set_block(w, 20, 5, 20, blocks::WATER);
    pmgr.players[idx].x = 20.5;
    pmgr.players[idx].y = 25.0;
    pmgr.players[idx].z = 20.5;
    pmgr.players[idx].on_ground = false;
    pmgr.players[idx].fall_distance = 0.0;
    let _ = player::update_movement_in_world(pmgr.players[idx], w, 20.5, 10.0, 20.5, false);
    assert(pmgr.players[idx].fall_distance == 15.0);
    let water_fall_dmg = player::update_movement_in_world(pmgr.players[idx], w, 20.5, 5.0, 20.5, true);
    assert(water_fall_dmg == 0.0 && pmgr.players[idx].fall_distance == 0.0);

    // Void damage below Overworld min_y - 64 = -128 kills with "fell out of the world" (BH-R1-170)
    pmgr.players[idx].y = -130.0;
    pmgr.players[idx].health = 4.0;
    pmgr.players[idx].void_tick_cooldown = 0;
    let void_out = player::tick_player_environment(pmgr.players[idx], w);
    assert(void_out.died && !pmgr.players[idx].alive);
    assert(pmgr.players[idx].pending_death_msg == "Alex fell out of the world");

    // Death message formatter coverage
    var dm: u8[>..] = [];
    player::format_death_message("Steve", "mob", "Zombie", dm);
    assert(dm == "Steve was slain by Zombie");
    dm.clear();
    player::format_death_message("Steve", "lava", "", dm);
    assert(dm == "Steve tried to swim in lava");
    dm.clear();
    player::format_death_message("Steve", "explosion", "Creeper", dm);
    assert(dm == "Steve was blown up by Creeper");
}

fn test_player_persistence_json_and_quarantine() {
    let dir = "worlds_entity_persist_tmp";
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "JsonTester", version::Edition.Java, -123.625, 64.125, 45.875, 2);
    pmgr.players[idx].yaw = 135.5;
    pmgr.players[idx].pitch = -22.25;
    pmgr.players[idx].health = 17.5;
    pmgr.players[idx].hunger_state.food = 16;
    pmgr.players[idx].hunger_state.saturation = 3.25;
    pmgr.players[idx].hunger_state.exhaustion = 1.75;
    pmgr.players[idx].selected_slot = 4;
    pmgr.players[idx].xp_state.total_xp = 352;
    pmgr.players[idx].inventory[0] = item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1, durability: 42 };
    pmgr.players[idx].inventory[20] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 64, durability: 0 };
    pmgr.players[idx].inventory[player::SLOT_CHESTPLATE] = item::ItemStack { item_id: item::ITEM_DIAMOND_CHESTPLATE, count: 1, durability: 10 };
    pmgr.players[idx].inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: item::ITEM_TORCH, count: 12, durability: 0 };
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_SPEED, 1, 400));
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_FIRE_RESISTANCE, 0, 600));
    pmgr.players[idx].has_respawn_point = true;
    pmgr.players[idx].respawn_x = 128.5;
    pmgr.players[idx].respawn_y = 70.0;
    pmgr.players[idx].respawn_z = -64.5;
    pmgr.players[idx].times_slept_in_straw_bed = 3;

    assert(player_persistence::save_player(dir, pmgr.players[idx]));

    var pmgr2 = player::Manager {};
    let idx2 = player::spawn_player(pmgr2, "JsonTester", version::Edition.Java, 0.0, 0.0, 0.0, 0);
    assert(player_persistence::load_player(dir, pmgr2.players[idx2]));
    let p2 = pmgr2.players[idx2];
    assert(abs(p2.x - (-123.625)) < 0.0001);
    assert(abs(p2.y - 64.125) < 0.0001);
    assert(abs(p2.z - 45.875) < 0.0001);
    assert(abs((p2.yaw as f64) - 135.5) < 0.01);
    assert(abs((p2.pitch as f64) - (-22.25)) < 0.01);
    assert(abs((p2.health as f64) - 17.5) < 0.01);
    assert(p2.hunger_state.food == 16);
    assert(abs((p2.hunger_state.saturation as f64) - 3.25) < 0.01);
    assert(abs((p2.hunger_state.exhaustion as f64) - 1.75) < 0.01);
    assert(p2.gamemode == 2 && p2.selected_slot == 4 && p2.xp_state.level == 16);
    assert(p2.inventory[0].item_id == item::ITEM_DIAMOND_SWORD && p2.inventory[0].durability == 42);
    assert(p2.inventory[20].item_id == item::ITEM_COBBLESTONE && p2.inventory[20].count == 64);
    assert(p2.inventory[player::SLOT_CHESTPLATE].item_id == item::ITEM_DIAMOND_CHESTPLATE);
    assert(p2.inventory[player::SLOT_OFFHAND].item_id == item::ITEM_TORCH && p2.inventory[player::SLOT_OFFHAND].count == 12);
    assert(p2.effects.len == 2);
    assert(player::has_effect(pmgr2.players[idx2], player::EFFECT_SPEED));
    assert(player::has_effect(pmgr2.players[idx2], player::EFFECT_FIRE_RESISTANCE));
    assert(p2.has_respawn_point);
    assert(abs(p2.respawn_x - 128.5) < 0.0001);
    assert(abs(p2.respawn_y - 70.0) < 0.0001);
    assert(abs(p2.respawn_z - (-64.5)) < 0.0001);
    assert(p2.times_slept_in_straw_bed == 3);

    // Numeric bounds validation on malformed/out-of-range JSON values
    let bounds_path = "worlds_entity_persist_tmp/BoundsUser.json";
    let bounds_json = "{\"food\":1e30,\"saturation\":-5.0,\"exhaustion\":-2.5,\"fire_ticks\":1e30,\"xp_level\":-12,\"xp_progress\":1.75,\"inventory\":[{\"slot\":0,\"id\":70000,\"count\":1,\"durability\":0},{\"slot\":1,\"id\":4,\"count\":3,\"durability\":-99999},{\"slot\":2,\"id\":4,\"count\":100,\"durability\":99999}]}";
    assert(write_file(bounds_path, bounds_json));
    let idx4 = player::spawn_player(pmgr2, "BoundsUser", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    assert(player_persistence::load_player(dir, pmgr2.players[idx4]));
    assert(pmgr2.players[idx4].hunger_state.food == 20);
    assert(pmgr2.players[idx4].hunger_state.saturation == 0.0);
    assert(pmgr2.players[idx4].hunger_state.exhaustion == 0.0);
    assert(pmgr2.players[idx4].xp_state.level == 0 && pmgr2.players[idx4].xp_state.progress >= 0.0 && pmgr2.players[idx4].xp_state.progress < 1.0);
    assert(item::is_empty(pmgr2.players[idx4].inventory[0])); // id 70000 > 65535 rejected
    assert(pmgr2.players[idx4].inventory[1].durability == -32768);
    assert(pmgr2.players[idx4].inventory[2].count == 64 && pmgr2.players[idx4].inventory[2].durability == 32767);
    let _ = delete_file(bounds_path);

    // Corrupt JSON quarantine test
    let bad_path = "worlds_entity_persist_tmp/CorruptUser.json";
    assert(write_file(bad_path, "{broken json!!![[["));
    let idx3 = player::spawn_player(pmgr2, "CorruptUser", version::Edition.Java, 5.0, 65.0, 5.0, 0);
    assert(!player_persistence::load_player(dir, pmgr2.players[idx3]));
    assert(!file_exists(bad_path));
    assert(is_dir("worlds_entity_persist_tmp/quarantine"));

    // Verify quarantined file exists and clean up temp directory
    var qlist: u8[>..] = [];
    assert(list_dir("worlds_entity_persist_tmp/quarantine", qlist));
    assert(qlist.len > 0);
    var pos: i64 = 0;
    while pos < qlist.len {
        var end = pos;
        while end < qlist.len && qlist[end] != '\n' { end++; }
        if end > pos {
            var qfile: u8[>..] = [];
            format(qfile, "worlds_entity_persist_tmp/quarantine/", qlist[pos..end]);
            let _ = delete_file(qfile);
        }
        pos = end + 1;
    }
    let _ = delete_dir("worlds_entity_persist_tmp/quarantine");
    let _ = delete_file("worlds_entity_persist_tmp/JsonTester.json");
    let _ = delete_dir(dir);
}

fn test_spatial_negative_coords_and_player_push() {
    // Regression test for negative coordinate cell_hash crash bug
    let neg_coords: i32[6] = [-1, -2, -17, -128, -99999, -2000000000];
    for i in 6 {
        let h = spatial::cell_hash(neg_coords[i], neg_coords[5 - i]);
        assert(h >= 0 && h < spatial::GRID_BUCKETS);
    }

    // Bodies at negative X/Z coordinates must push cleanly without out-of-bounds panic
    var bodies: spatial::Body[3] = [
        spatial::Body { id: 1, x: -25.4, y: 64.0, z: -18.2, radius: 0.4 },
        spatial::Body { id: 2, x: -25.2, y: 64.0, z: -18.2, radius: 0.4 },
        spatial::Body { id: 3, x: -1000.0, y: 64.0, z: -1000.0, radius: 0.4 },
    ];
    spatial::resolve_pushes(bodies);
    assert(bodies[0].push_x < 0.0 && bodies[1].push_x > 0.0);
    assert(bodies[2].push_x == 0.0 && bodies[2].push_z == 0.0);

    // Player-to-player collision pushing (internal/player/push.go parity)
    var pmgr = player::Manager {};
    let p0 = player::spawn_player(pmgr, "P0", version::Edition.Java, -10.0, 64.0, -10.0, 0);
    let p1 = player::spawn_player(pmgr, "P1", version::Edition.Bedrock, -9.8, 64.0, -10.0, 0);
    let p2 = player::spawn_player(pmgr, "P2Air", version::Edition.Java, -9.9, 64.2, -10.0, 0);
    let p3 = player::spawn_player(pmgr, "P3Spec", version::Edition.Java, -9.9, 64.0, -10.0, 3);
    pmgr.players[p0].on_ground = true;
    pmgr.players[p1].on_ground = true;
    pmgr.players[p2].on_ground = false; // airborne player MUST NOT be pushed
    pmgr.players[p3].on_ground = true;  // spectator MUST NOT push or be pushed

    let pushes = spatial::resolve_player_pushes(pmgr);
    assert(pushes.len == 2); // Only grounded P0 and P1
    var saw_p0 = false;
    var saw_p1 = false;
    for pu in pushes {
        assert(pu.entity_id != pmgr.players[p2].entity_id);
        assert(pu.entity_id != pmgr.players[p3].entity_id);
        if pu.entity_id == pmgr.players[p0].entity_id {
            assert(pu.vx < 0.0 && pu.vy == 0.0);
            saw_p0 = true;
        }
        if pu.entity_id == pmgr.players[p1].entity_id {
            assert(pu.vx > 0.0 && pu.vy == 0.0);
            saw_p1 = true;
        }
    }
    assert(saw_p0 && saw_p1);

    // Isolate P0/P1 pair for cross-dim, hurt/KB/grace, sleeping, riding, and exact-overlap checks
    pmgr.players[p2].online = false;

    // Cross-dimension players must never push each other
    pmgr.players[p1].dim = 1;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);
    pmgr.players[p1].dim = 0;

    // Hurt / knockback / grace / sleeping / riding players must be excluded from push
    pmgr.players[p1].hurt_time = 10;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);
    pmgr.players[p1].hurt_time = 0;
    pmgr.players[p1].pending_kb = true;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);
    pmgr.players[p1].pending_kb = false;
    pmgr.players[p1].kb_grace_ticks = 5;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);
    pmgr.players[p1].kb_grace_ticks = 0;
    pmgr.players[p1].sleeping = true;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);
    pmgr.players[p1].sleeping = false;
    pmgr.players[p1].riding_entity_id = 999;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);
    pmgr.players[p1].riding_entity_id = -1;

    // Exact overlap (dx=0, dz=0) must separate deterministically along X by entity_id
    pmgr.players[p1].x = -10.0;
    pmgr.players[p1].z = -10.0;
    let exact_pushes = spatial::resolve_player_pushes(pmgr);
    assert(exact_pushes.len == 2);
    var ex0 = 0.0;
    var ex1 = 0.0;
    for pu in exact_pushes {
        if pu.entity_id == pmgr.players[p0].entity_id { ex0 = pu.vx; }
        if pu.entity_id == pmgr.players[p1].entity_id { ex1 = pu.vx; }
    }
    assert(ex0 < 0.0 && ex1 > 0.0);
}

fn test_astar_pathfinding_smoothing_and_profiles() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 99);
    // Superflat grass at y=-61, walkable feet at y=-60.
    // 1. Wall at x=2, z=-1..1
    for wz in -1..2 {
        world::set_block(w, 2, -60, wz as i32, blocks::STONE);
        world::set_block(w, 2, -59, wz as i32, blocks::STONE);
    }
    let path = pathfind::find_path(w, 0, -60, 0, 4, -60, 0, 256);
    assert(path.len >= 3);
    assert(path[0].x == 0 && path[0].z == 0);
    assert(path[path.len - 1].x == 4 && path[path.len - 1].z == 0);
    for wp in path {
        assert(!(wp.x == 2 && wp.z >= -1 && wp.z <= 1));
    }

    // 2. LOS smoothing across an open diagonal collapses a 10-step Manhattan path to 2 endpoints
    let diag = pathfind::find_path(w, 10, -60, 10, 15, -60, 15, 256);
    assert(diag.len == 2);
    assert(diag[0].x == 10 && diag[0].z == 10);
    assert(diag[1].x == 15 && diag[1].z == 15);

    // 3. Navigation profiles: AvoidWater vs Swim across a water channel at x=-6, z=-3..3
    for wz in -3..4 {
        world::set_block(w, -6, -61, wz as i32, blocks::WATER);
        world::set_block(w, -6, -60, wz as i32, blocks::WATER);
    }
    let avoid_prof = pathfind::profile_for_nav(pathfind::NavType.AvoidWater);
    let avoid_res = pathfind::find_path_with_profile(w, -4, -60, 0, -8, -60, 0, 512, avoid_prof);
    assert(avoid_res.found);
    for wp in avoid_res.nodes {
        assert(!(wp.x == -6 && wp.z >= -3 && wp.z <= 3));
    }

    let swim_prof = pathfind::profile_for_nav(pathfind::NavType.Swim);
    let swim_res = pathfind::find_path_with_profile(w, -4, -60, 0, -8, -60, 0, 256, swim_prof);
    assert(swim_res.found && swim_res.nodes.len == 2); // straight through water!

    // 4. Climb profile clears a 2-block high ledge where Walk cannot
    world::set_block(w, 20, -60, 0, blocks::STONE);
    world::set_block(w, 20, -59, 0, blocks::STONE);
    let climb_prof = pathfind::profile_for_nav(pathfind::NavType.Climb);
    let climb_res = pathfind::find_path_with_profile(w, 19, -60, 0, 20, -58, 0, 128, climb_prof);
    assert(climb_res.found && climb_res.nodes[climb_res.nodes.len - 1].y == -58);

    // 5. CanOpenDoors profile flag for zombie species
    let zprof = pathfind::nav_profile_for_species("minecraft:zombie");
    assert(zprof.can_open_doors);
}

fn test_all_24_mob_species_and_sounds() {
    let go_species: const u8[:][24] = [
        "zombie", "husk", "zombie_villager", "drowned",
        "skeleton", "stray", "bogged", "wither_skeleton",
        "creeper", "spider", "cave_spider", "enderman",
        "slime", "magma_cube", "witch", "phantom",
        "blaze", "ghast", "piglin", "cow",
        "pig", "sheep", "chicken", "iron_golem",
    ];
    var mstore = mob::Store {};
    for i in 24 {
        let sp_id = mob::species_from_name(go_species[i]);
        let def = mob::def_by_id(sp_id);
        assert(def.max_health > 0.0 && def.width > 0.0 && def.height > 0.0 && def.follow_range > 0.0);
        assert(sound::hurt_sound_for(def.name).len > 0);
        assert(sound::death_sound_for(def.name).len > 0);
        let eid = mob::spawn_by_name(mstore, go_species[i], i * 3.0, 4.0, 0.0);
        assert(eid >= 10000);
    }
    assert(mob::alive_count(mstore) == 24);

    // Verify species-specific flags
    assert(mob::def_by_id(mob::MOB_ZOMBIE).breaks_doors && mob::def_by_id(mob::MOB_ZOMBIE).burns_in_daylight);
    assert(!mob::def_by_id(mob::MOB_HUSK).burns_in_daylight && mob::def_by_id(mob::MOB_HUSK).on_hit_effect == player::EFFECT_HUNGER);
    assert(mob::def_by_id(mob::MOB_DROWNED).movement_mode == mob::MOVE_SWIM && mob::def_by_id(mob::MOB_DROWNED).has_ranged);
    assert(mob::def_by_id(mob::MOB_STRAY).ranged_proj_kind == mob::RANGED_ARROW_SLOWNESS);
    assert(mob::def_by_id(mob::MOB_BOGGED).ranged_proj_kind == mob::RANGED_ARROW_POISON && mob::def_by_id(mob::MOB_BOGGED).max_health == 16.0);
    assert(mob::def_by_id(mob::MOB_WITHER_SKELETON).fire_immune && mob::def_by_id(mob::MOB_WITHER_SKELETON).on_hit_effect == player::EFFECT_WITHER);
    assert(mob::def_by_id(mob::MOB_CAVE_SPIDER).on_hit_effect == player::EFFECT_POISON);
    assert(mob::def_by_id(mob::MOB_SPIDER).aggressive_at_night && mob::def_by_id(mob::MOB_SPIDER).movement_mode == mob::MOVE_CLIMB);
    assert(mob::def_by_id(mob::MOB_ENDERMAN).aggravated_by_gaze && mob::def_by_id(mob::MOB_ENDERMAN).water_sensitive);
    assert(mob::def_by_id(mob::MOB_MAGMA_CUBE).split_on_death && mob::def_by_id(mob::MOB_MAGMA_CUBE).fire_immune);
    assert(mob::def_by_id(mob::MOB_WITCH).ranged_proj_kind == mob::RANGED_SPLASH_POTION && mob::def_by_id(mob::MOB_WITCH).max_health == 26.0);
    assert(mob::def_by_id(mob::MOB_PHANTOM).movement_mode == mob::MOVE_FLY);
    assert(mob::def_by_id(mob::MOB_BLAZE).ranged_proj_kind == mob::RANGED_SMALL_FIREBALL);
    assert(mob::def_by_id(mob::MOB_GHAST).ranged_proj_kind == mob::RANGED_LARGE_FIREBALL && mob::def_by_id(mob::MOB_GHAST).movement_mode == mob::MOVE_HOVER);
    assert(mob::def_by_id(mob::MOB_PIGLIN).aggressive_unless_gold);
    assert(mob::def_by_id(mob::MOB_IRON_GOLEM).max_health == 100.0 && mob::def_by_id(mob::MOB_IRON_GOLEM).throw_damage > 0.0);

    // Hurt & death sound emission + Magma Cube split on death
    mob::clear_queues(mstore);
    let _ = mob::damage_mob(mstore, 0, 2.0); // hurt zombie
    assert(mstore.pending_sounds.len == 1 && mstore.pending_sounds[0].sound_id == "minecraft:entity.zombie.hurt");
    let mc_idx = 13; // magma_cube
    assert(mstore.mobs[mc_idx].species == mob::MOB_MAGMA_CUBE);
    let before = mob::alive_count(mstore);
    let _ = mob::damage_mob(mstore, mc_idx, 50.0);
    assert(mob::alive_count(mstore) == before + 1); // 1 died, 2 smaller magma_cubes spawned
    assert(mstore.mobs[mstore.mobs.len - 1].species == mob::MOB_MAGMA_CUBE);
    var saw_death_sound = false;
    for ev in mstore.pending_sounds {
        if ev.sound_id == "minecraft:entity.magma_cube.death" { saw_death_sound = true; }
    }
    assert(saw_death_sound);
}

fn test_mob_ai_goals_ranged_and_behaviors() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 12);
    var r = rng { 42 };

    // 1. Zombie A* chase + Baby Zombie 1.5x speed + Daylight burning
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "Steve", version::Edition.Bedrock, 6.0, -60.0, 0.0, 0);
    var mstore = mob::Store {};
    let _ = mob::spawn_with_options(mstore, mob::MOB_ZOMBIE, 0.0, -60.0, 0.0, 1, false);
    let _ = mob::spawn_with_options(mstore, mob::MOB_ZOMBIE, 0.0, -60.0, 2.0, 1, true); // baby zombie
    let _ = mob::spawn(mstore, mob::MobKind.Cow, 10.0, -60.0, 10.0);

    let adult_x0 = mstore.mobs[0].x;
    let baby_x0 = mstore.mobs[1].x;
    for _ in 5 { mob::tick_all(mstore, w, pmgr, r); }
    assert(mstore.mobs[0].x > adult_x0);
    assert((mstore.mobs[1].x - baby_x0) > (mstore.mobs[0].x - adult_x0)); // baby moves 1.5x faster!

    // Daylight burning on Zombie (daytime=1000 < 12000)
    let zhp = mstore.mobs[0].health;
    for _ in 20 { mob::tick_all(mstore, w, pmgr, r); }
    assert(mstore.mobs[0].health < zhp);

    // Passive Cow panic on hurt
    let _ = mob::damage_mob(mstore, 2, 2.0);
    assert(mstore.mobs[2].panic_ticks == mob::PANIC_DURATION_TICKS);

    // 2. Spider day-neutrality vs night-hostility
    var sp_store = mob::Store {};
    let _ = mob::spawn_by_id(sp_store, mob::MOB_SPIDER, 0.0, -60.0, 0.0);
    w.daytime = 6000; // bright day
    mob::tick_all(sp_store, w, pmgr, r);
    assert(sp_store.mobs[0].target_entity_id == -1);
    w.daytime = 18000; // midnight
    mob::tick_all(sp_store, w, pmgr, r);
    assert(sp_store.mobs[0].target_entity_id == pmgr.players[0].entity_id);

    // 3. Piglin gold-neutrality (wearing_gold)
    var pig_store = mob::Store {};
    let _ = mob::spawn_by_id(pig_store, mob::MOB_PIGLIN, 0.0, -60.0, 0.0);
    pmgr.players[0].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: player::ITEM_GOLD_HELMET, count: 1 };
    mob::tick_all(pig_store, w, pmgr, r);
    assert(pig_store.mobs[0].target_entity_id == -1);
    pmgr.players[0].inventory[player::SLOT_HELMET] = item::empty_stack();
    mob::tick_all(pig_store, w, pmgr, r);
    assert(pig_store.mobs[0].target_entity_id == pmgr.players[0].entity_id);

    // 4. Enderman gaze aggro & water damage
    var end_store = mob::Store {};
    let _ = mob::spawn_by_id(end_store, mob::MOB_ENDERMAN, 0.0, -60.0, 6.0);
    var gaze_pmgr = player::Manager {};
    let gp = player::spawn_player(gaze_pmgr, "StarePlayer", version::Edition.Java, 0.0, -60.0, 0.0, 0);
    gaze_pmgr.players[gp].yaw = 180.0; // looking away (-Z)
    gaze_pmgr.players[gp].pitch = 0.0;
    mob::tick_all(end_store, w, gaze_pmgr, r);
    assert(end_store.mobs[0].target_entity_id == -1);

    gaze_pmgr.players[gp].yaw = 0.0; // looking straight at +Z Enderman head!
    gaze_pmgr.players[gp].pitch = 0.0;
    mob::tick_all(end_store, w, gaze_pmgr, r);
    assert(end_store.mobs[0].target_entity_id == gaze_pmgr.players[gp].entity_id);
    // Gaze anger expires cleanly after 600 ticks when player looks away
    gaze_pmgr.players[gp].yaw = 180.0;
    end_store.mobs[0].ai_tick = end_store.mobs[0].anger_expire_tick + 1;
    mob::tick_all(end_store, w, gaze_pmgr, r);
    assert(end_store.mobs[0].target_entity_id == -1 && end_store.mobs[0].anger_target_id == -1);

    // Enderman water damage (5x5 water pool so random wander/floating stays submerged)
    for wx in 28..33 {
        for wz in 28..33 {
            world::set_block(w, wx as i32, -60, wz as i32, blocks::WATER);
        }
    }
    let _ = mob::spawn_by_id(end_store, mob::MOB_ENDERMAN, 30.5, -60.0, 30.5);
    let ehp = end_store.mobs[1].health;
    for _ in 20 { mob::tick_all(end_store, w, gaze_pmgr, r); }
    assert(end_store.mobs[1].health < ehp);

    // 5. Creeper fuse & detonation queue (with fuse sound) + process_mob_explosions integration
    var cr_store = mob::Store {};
    let _ = mob::spawn_by_id(cr_store, mob::MOB_CREEPER, 0.0, -60.0, 0.0);
    var cr_pmgr = player::Manager {};
    let cr_p = player::spawn_player(cr_pmgr, "CreeperTarget", version::Edition.Java, 1.5, -60.0, 0.0, 0);
    for _ in 35 { mob::tick_all(cr_store, w, cr_pmgr, r); }
    assert(!cr_store.mobs[0].alive && cr_store.pending_explosions.len == 1);
    var saw_fuse = false;
    for ev in cr_store.pending_sounds {
        if ev.sound_id == sound::SOUND_CREEPER_FUSE { saw_fuse = true; }
    }
    assert(saw_fuse);
    let boom_cnt = combat_sim::process_mob_explosions(cr_store, w, cr_pmgr, false);
    assert(boom_cnt == 1 && cr_pmgr.players[cr_p].health < 20.0);

    // 5b. Creeper fuse decays back to 0 / Idle when target is lost (disconnect/death/out of follow range)
    var cr_decay = mob::Store {};
    let _ = mob::spawn_by_id(cr_decay, mob::MOB_CREEPER, 0.0, -60.0, 0.0);
    var cr_dpmgr = player::Manager {};
    let cr_dp = player::spawn_player(cr_dpmgr, "CreeperLeaver", version::Edition.Java, 1.5, -60.0, 0.0, 0);
    for _ in 15 { mob::tick_all(cr_decay, w, cr_dpmgr, r); }
    assert(cr_decay.mobs[0].fuse_progress > 0 && cr_decay.mobs[0].alive);
    cr_dpmgr.players[cr_dp].online = false; // target disconnects -> target_idx == -1
    for _ in 20 { mob::tick_all(cr_decay, w, cr_dpmgr, r); }
    assert(cr_decay.mobs[0].alive && cr_decay.mobs[0].fuse_progress == 0 && cr_decay.mobs[0].ai_state != mob::AIState.Fuse);

    // 5c. Spider leap does not clip into a solid wall between Spider and target
    // 1-block stone wall at feet (y=-60) preserves LOS over top (y=-59) so LeapAtTargetGoal fires!
    for wz in -1..2 {
        world::set_block(w, 41, -60, wz as i32, blocks::STONE);
    }
    var leap_store = mob::Store {};
    let _ = mob::spawn_by_id(leap_store, mob::MOB_SPIDER, 40.6, -60.0, 0.0);
    var leap_pmgr = player::Manager {};
    let _ = player::spawn_player(leap_pmgr, "BehindWall", version::Edition.Java, 43.0, -60.0, 0.0, 0);
    w.daytime = 18000;
    mob::tick_all(leap_store, w, leap_pmgr, r);
    assert(leap_store.mobs[0].jump_cooldown == 6); // LeapAtTargetGoal actually triggered
    assert(leap_store.mobs[0].x < 40.75);          // blocked by wall at x=41, no clip into [41,42)

    // 6. Ranged mob projectile queue (Skeleton/Stray/Bogged/Witch/Blaze/Ghast: NO instant hitscan!)
    var rng_store = mob::Store {};
    let _ = mob::spawn_by_id(rng_store, mob::MOB_SKELETON, 0.0, -60.0, 0.0);
    let _ = mob::spawn_by_id(rng_store, mob::MOB_STRAY, 0.0, -60.0, 2.0);
    let _ = mob::spawn_by_id(rng_store, mob::MOB_WITCH, 0.0, -60.0, -2.0);
    let _ = mob::spawn_by_id(rng_store, mob::MOB_BLAZE, 0.0, -58.0, 4.0);
    let _ = mob::spawn_by_id(rng_store, mob::MOB_GHAST, -8.0, -55.0, 0.0);
    var rng_pmgr = player::Manager {};
    let rp = player::spawn_player(rng_pmgr, "ArcherTarget", version::Edition.Java, 9.0, -60.0, 0.0, 0);
    w.daytime = 18000;
    for _ in 45 { mob::tick_all(rng_store, w, rng_pmgr, r); }
    // Player took ZERO instant hitscan damage; instead projectiles were queued!
    assert(rng_pmgr.players[rp].health == 20.0);
    assert(rng_store.pending_projectiles.len >= 5);
    // Drain mob projectiles into combat_sim ProjectileStore
    var drained_ps = combat_sim::ProjectileStore {};
    let drained_cnt = combat_sim::drain_mob_projectiles(rng_store, drained_ps);
    assert(drained_cnt >= 5 && rng_store.pending_projectiles.len == 0 && drained_ps.items.len == drained_cnt);

    // 7. Passive food temptation (wheat lures Cow; non-food legacy IDs 391/295 do NOT tempt Pig/Chicken)
    var cow_store = mob::Store {};
    let _ = mob::spawn_by_id(cow_store, mob::MOB_COW, 0.0, 4.0, 0.0);
    var cow_pmgr = player::Manager {};
    let cp = player::spawn_player(cow_pmgr, "Farmer", version::Edition.Java, 5.0, 4.0, 0.0, 0);
    cow_pmgr.players[cp].inventory[0] = item::ItemStack { item_id: item::ITEM_WHEAT, count: 1 };
    let cow_x0 = cow_store.mobs[0].x;
    for _ in 10 { mob::tick_all(cow_store, w, cow_pmgr, r); }
    assert(cow_store.mobs[0].x > cow_x0);

    cow_pmgr.players[cp].inventory[0] = item::ItemStack { item_id: 391, count: 1 };
    assert(!mob::player_holds_food(cow_pmgr.players[cp], "minecraft:carrot"));
    cow_pmgr.players[cp].inventory[0] = item::ItemStack { item_id: 1378, count: 1 };
    assert(mob::player_holds_food(cow_pmgr.players[cp], "minecraft:carrot"));
    cow_pmgr.players[cp].inventory[0] = item::ItemStack { item_id: 295, count: 1 };
    assert(!mob::player_holds_food(cow_pmgr.players[cp], "minecraft:wheat_seeds"));
    cow_pmgr.players[cp].inventory[0] = item::ItemStack { item_id: 1065, count: 1 };
    assert(mob::player_holds_food(cow_pmgr.players[cp], "minecraft:wheat_seeds"));

    // 8. Natural despawn distances (>128 immediate, >32 random after idle, persistence_required exempt)
    var desp_store = mob::Store {};
    let _ = mob::spawn_by_id(desp_store, mob::MOB_ZOMBIE, 200.0, 4.0, 0.0);
    let _ = mob::spawn_by_id(desp_store, mob::MOB_ZOMBIE, 200.0, 4.0, 2.0);
    let _ = mob::spawn_by_id(desp_store, mob::MOB_ZOMBIE, 50.0, 4.0, 0.0); // >32 & <=128 random despawn zone
    desp_store.mobs[1].persistence_required = true;
    mob::tick_all(desp_store, w, cow_pmgr, r);
    assert(!desp_store.mobs[0].alive && desp_store.mobs[0].despawn);
    assert(desp_store.mobs[1].alive);
    assert(desp_store.mobs[2].alive && desp_store.mobs[2].no_player_ticks == 1);
    desp_store.mobs[2].no_player_ticks = 600;
    var r_desp = rng { 1 };
    var despawned_mid = false;
    for _ in 4000 {
        if mob::despawn_system(desp_store.mobs[2], mob::def_by_id(mob::MOB_ZOMBIE), cow_pmgr, r_desp) {
            despawned_mid = true;
            break;
        }
    }
    assert(despawned_mid && !desp_store.mobs[2].alive);
}

fn test_projectiles_7_kinds_and_explosions() {
    // Verify all 7 projectile kinds and gravity/name mappings
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_ARROW) == "arrow");
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_SPECTRAL_ARROW) == "spectral_arrow");
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_SNOWBALL) == "snowball");
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_EGG) == "egg");
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_TRIDENT) == "trident");
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_FIREBALL) == "fireball");
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_SPLASH_POTION) == "splash_potion");
    assert(combat_sim::gravity_for_kind(combat_sim::PROJ_FIREBALL) == 0.0);
    assert(combat_sim::gravity_for_kind(combat_sim::PROJ_SNOWBALL) < combat_sim::gravity_for_kind(combat_sim::PROJ_ARROW));

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 55);
    var pmgr = player::Manager {};
    let p_idx = player::spawn_player(pmgr, "ProjVictim", version::Edition.Java, 4.0, 4.0, 0.0, 0);
    var mstore = mob::Store {};
    let _ = mob::spawn_by_id(mstore, mob::MOB_BLAZE, 4.0, 5.0, 6.0);

    var pstore = combat_sim::ProjectileStore {};
    // 1. Fast spectral arrow swept 4-substep hits player cleanly without tunneling
    let _ = combat_sim::spawn_projectile_kind(
        pstore, 999, false, combat_sim::PROJ_SPECTRAL_ARROW,
        0.0, 4.9, 0.0, 2.2, 0.02, 0.0, 5.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    // 2. Snowball hits Blaze and deals vanilla 3.0 damage
    let _ = combat_sim::spawn_projectile_kind(
        pstore, pmgr.players[p_idx].entity_id, false, combat_sim::PROJ_SNOWBALL,
        0.0, 5.8, 6.0, 1.8, 0.02, 0.0, 0.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    // 3. Fast arrow stopped by 1-block thin stone wall (4-substep prevents tunneling through walls!)
    world::set_block(w, 2, 5, -6, blocks::STONE);
    let _ = combat_sim::spawn_projectile_kind(
        pstore, 999, false, combat_sim::PROJ_TRIDENT,
        0.5, 5.5, -6.0, 2.4, 0.0, 0.0, 8.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    // 4. Splash potion applies Poison AoE on block hit near player
    world::set_block(w, 4, 3, 0, blocks::STONE);
    let _ = combat_sim::spawn_projectile_kind(
        pstore, 999, true, combat_sim::PROJ_SPLASH_POTION,
        4.0, 4.5, 0.0, 0.0, -0.5, 0.0, 0.0, 0.0, player::EFFECT_POISON, 0, 100,
    );
    // 5. Egg and Fireball flight check
    let _ = combat_sim::spawn_projectile_kind(
        pstore, 999, false, combat_sim::PROJ_EGG,
        0.0, 9.0, 15.0, 1.0, 0.0, 0.0, 0.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let fb_id = combat_sim::spawn_projectile_kind(
        pstore, 999, true, combat_sim::PROJ_FIREBALL,
        0.0, 9.0, 20.0, 1.0, 0.0, 0.0, 6.0, 1.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = fb_id;

    var hits: i32 = 0;
    for _ in 5 {
        hits += combat_sim::tick_projectiles_full(pstore, w, pmgr, mstore);
    }
    assert(hits >= 2);
    assert(pmgr.players[p_idx].health == 15.0);
    assert(player::has_effect(pmgr.players[p_idx], player::EFFECT_POISON));
    assert(mstore.mobs[0].health == 17.0); // Blaze took 3.0 snowball damage!
    assert(!pstore.items[2].alive && pstore.items[2].x < 3.0); // Trident stopped by 1-block wall at x=2!
    assert(pstore.items[5].alive && abs(pstore.items[5].y - (9.0)) < 0.001); // Fireball zero-gravity flat flight!

    // Explosion AABB ray-exposure & knockback test:
    // Exposed player at (20, 4, 0) vs Shielded player behind obsidian wall at (14, 4, 0)
    var exp_pmgr = player::Manager {};
    let exposed = player::spawn_player(exp_pmgr, "Exposed", version::Edition.Java, 20.0, 4.0, 0.0, 0);
    let shielded = player::spawn_player(exp_pmgr, "Shielded", version::Edition.Java, 14.0, 4.0, 0.0, 0);
    // Solid 3x3 obsidian blast wall at x=16 between explosion at (17.5, 4.5, 0.0) and shielded player at x=14
    for wy in 4..7 {
        for wz in -2..3 {
            world::set_block(w, 16, wy as i32, wz as i32, blocks::OBSIDIAN);
        }
    }
    var exp_mobs = mob::Store {};
    let res = combat_sim::explode_detailed(w, exp_pmgr, exp_mobs, 17.5, 4.5, 0.0, 3.0, true);
    assert(res.players.len == 1);
    assert(res.players[0].entity_id == exp_pmgr.players[exposed].entity_id);
    assert(res.players[0].exposure > 0.9);
    assert(res.players[0].damage > 0.0);
    assert(exp_pmgr.players[exposed].push_vx > 0.0 && exp_pmgr.players[exposed].push_vy > 0.0);
    assert(exp_pmgr.players[exposed].health < 20.0);
    // Shielded player behind obsidian wall took ZERO damage and ZERO knockback!
    assert(exp_pmgr.players[shielded].health == 20.0);
    assert(exp_pmgr.players[shielded].push_vx == 0.0);

    // Fireball impact blast damages nearby mobs when ticked via tick_projectiles_full
    var fb_mobs = mob::Store {};
    let _ = mob::spawn_by_id(fb_mobs, mob::MOB_ZOMBIE, 30.0, 4.0, 0.0);
    var fb_pmgr = player::Manager {};
    var fb_ps = combat_sim::ProjectileStore {};
    world::set_block(w, 32, 5, 0, blocks::STONE);
    let _ = combat_sim::spawn_projectile_kind(
        fb_ps, 999, true, combat_sim::PROJ_FIREBALL,
        31.2, 5.5, 0.0, 1.0, 0.0, 0.0, 6.0, 2.5, player::EFFECT_NONE, 0, 0,
    );
    let fb_z_hp0 = fb_mobs.mobs[0].health;
    for _ in 3 {
        let _ = combat_sim::tick_projectiles_full(fb_ps, w, fb_pmgr, fb_mobs);
    }
    assert(!fb_ps.items[0].alive && fb_mobs.mobs[0].health < fb_z_hp0);

    // Slot recycling regression: spawning after dead projectiles/mobs reuses slots without unbounded growth
    let before_proj_len = pstore.items.len;
    let _ = combat_sim::spawn_projectile(pstore, 999, 0.0, 9.0, 30.0, 1.0, 0.0, 0.0, 2.0);
    assert(pstore.items.len == before_proj_len);

    var r_mob = rng { 7 };
    var rec_mobs = mob::Store {};
    let _ = mob::spawn_by_id(rec_mobs, mob::MOB_COW, 0.0, 4.0, 0.0);
    let _ = mob::damage_mob(rec_mobs, 0, 50.0);
    // Tick twice so dead_ticks >= 2 settles before reuse (safe for protocol kill-tick inspection)
    mob::tick_all(rec_mobs, w, exp_pmgr, r_mob);
    mob::tick_all(rec_mobs, w, exp_pmgr, r_mob);
    let _ = mob::spawn_by_id(rec_mobs, mob::MOB_PIG, 2.0, 4.0, 0.0);
    assert(rec_mobs.mobs.len == 1 && rec_mobs.mobs[0].species == mob::MOB_PIG && rec_mobs.mobs[0].alive);

    // Passive panic-on-hit resets walk_ticks immediately and flees away from attacker
    var panic_pmgr = player::Manager {};
    let atk_idx = player::spawn_player(panic_pmgr, "Attacker", version::Edition.Bedrock, 0.0, 4.0, 0.0, 0);
    let atk_eid = panic_pmgr.players[atk_idx].entity_id;
    var panic_mobs = mob::Store {};
    let _ = mob::spawn_by_id(panic_mobs, mob::MOB_COW, 2.5, 4.0, 0.0);
    panic_mobs.mobs[0].walk_ticks = 120; // Simulate active wander before being hit
    let _, dealt_p, killed_p = mob::damage_mob_by_attacker(panic_mobs, 0, atk_eid, 2.0, 0.3, 0.0);
    assert(dealt_p && !killed_p);
    assert(panic_mobs.mobs[0].hurt_by_entity_id == atk_eid);
    assert(panic_mobs.mobs[0].walk_ticks == 0 && panic_mobs.mobs[0].panic_ticks == mob::PANIC_DURATION_TICKS);
    let start_dist = sqrt(panic_mobs.mobs[0].x * panic_mobs.mobs[0].x + panic_mobs.mobs[0].z * panic_mobs.mobs[0].z);
    for _ in 10 {
        mob::tick_all(panic_mobs, w, panic_pmgr, r_mob);
    }
    let end_dist = sqrt(panic_mobs.mobs[0].x * panic_mobs.mobs[0].x + panic_mobs.mobs[0].z * panic_mobs.mobs[0].z);
    assert(end_dist > start_dist + 0.5);

    // LookAtPlayer updates independent head_yaw and head_pitch toward nearby player
    var look_mobs = mob::Store {};
    let _ = mob::spawn_by_id(look_mobs, mob::MOB_SHEEP, 0.0, 4.0, 3.0);
    look_mobs.mobs[0].look_ticks = 30;
    mob::tick_all(look_mobs, w, panic_pmgr, r_mob);
    assert(look_mobs.mobs[0].head_yaw != 0.0 || look_mobs.mobs[0].head_pitch != 0.0);

    // Shield blocking in melee (sneaking + offhand shield blocks sword/mob melee; axe disables/bypasses)
    let sh_id = item::id_by_name("minecraft:shield");
    let axe_id = item::id_by_name("minecraft:iron_axe");
    panic_pmgr.players[atk_idx].inventory[player::SLOT_OFFHAND_LEGACY] = item::ItemStack { item_id: sh_id, count: 1 };
    panic_pmgr.players[atk_idx].sneaking = true;
    panic_pmgr.players[atk_idx].health = 20.0;
    panic_pmgr.players[atk_idx].invuln_ticks = 0;
    let d_blk, was_blk = player::apply_melee_damage(panic_pmgr.players[atk_idx], 7.0, false, item::ITEM_DIAMOND_SWORD);
    assert(was_blk && d_blk == 0.0 && panic_pmgr.players[atk_idx].health == 20.0 && panic_pmgr.players[atk_idx].pending_shield_block);
    let d_axe, was_axe_blk = player::apply_melee_damage(panic_pmgr.players[atk_idx], 7.0, false, axe_id);
    assert(was_axe_blk && d_axe == 0.0 && panic_pmgr.players[atk_idx].health == 20.0 && panic_pmgr.players[atk_idx].shield_disable_ticks > 0);
    // Subsequent hit while shield is disabled deals full damage
    let d_after, was_after_blk = player::apply_melee_damage(panic_pmgr.players[atk_idx], 7.0, false, item::ITEM_DIAMOND_SWORD);
    assert(!was_after_blk && d_after > 0.0 && panic_pmgr.players[atk_idx].health < 20.0);

    // Primed TNT: 80-tick fuse, block removal, pop velocity, gravity, crafting_table/planks/chest/furnace
    // destruction, obsidian/bedrock/water preservation, and chain-ignition (10..30 tick fuse).
    var tnt_store = combat_sim::PrimedTntStore {};
    var tnt_pmgr = player::Manager {};
    var tnt_mobs = mob::Store {};
    var tnt_exps: combat_sim::ExplosionResult[>..] = [];
    // Clear 9x7x9 test volume around (40, 10, 40) with stone floor at y=9
    for fy in 9..16 {
        for fz in 36..45 {
            for fx in 36..45 {
                let blk = if fy == 9 { blocks::STONE } else { blocks::AIR };
                world::set_block(w, fx as i32, fy as i32, fz as i32, blk);
            }
        }
    }
    world::set_block(w, 40, 10, 40, blocks::TNT);
    world::set_block(w, 41, 10, 40, blocks::CRAFTING_TABLE);
    world::set_block(w, 39, 10, 40, blocks::OAK_PLANKS);
    world::set_block(w, 40, 10, 41, blocks::CHEST);
    world::set_block(w, 40, 10, 39, blocks::FURNACE);
    world::set_block(w, 42, 10, 40, blocks::TNT); // Chain-ignited TNT
    world::set_block(w, 40, 11, 41, blocks::OBSIDIAN);
    world::set_block(w, 40, 11, 39, blocks::BEDROCK);
    world::set_block(w, 38, 10, 40, blocks::WATER);

    let tid = combat_sim::spawn_primed_tnt_default(tnt_store, w, 40, 10, 40);
    assert(tid >= 65000);
    assert(world::get_block(w, 40, 10, 40) == blocks::AIR);
    assert(tnt_store.items.len == 1 && tnt_store.items[0].fuse_ticks == combat_sim::TNT_DEFAULT_FUSE);
    assert(tnt_store.items[0].vy == combat_sim::TNT_POP_VY);

    // Tick 79 times: should still be alive and not detonated yet
    for _ in 79 {
        let d = combat_sim::tick_primed_tnt(tnt_store, w, tnt_pmgr, tnt_mobs, tnt_exps);
        assert(d == 0);
    }
    assert(tnt_store.items[0].alive && tnt_store.items[0].fuse_ticks == 1);

    // Tick 80: detonates!
    let det = combat_sim::tick_primed_tnt(tnt_store, w, tnt_pmgr, tnt_mobs, tnt_exps);
    assert(det == 1 && !tnt_store.items[0].alive && tnt_exps.len == 1);
    assert(world::get_block(w, 41, 10, 40) == blocks::AIR); // crafting_table destroyed
    assert(world::get_block(w, 39, 10, 40) == blocks::AIR); // oak_planks destroyed
    assert(world::get_block(w, 40, 10, 41) == blocks::AIR); // chest destroyed
    assert(world::get_block(w, 40, 10, 39) == blocks::AIR); // furnace destroyed
    assert(world::get_block(w, 40, 11, 41) == blocks::OBSIDIAN); // obsidian preserved
    assert(world::get_block(w, 40, 11, 39) == blocks::BEDROCK);  // bedrock preserved
    assert(world::get_block(w, 38, 10, 40) == blocks::WATER);    // water preserved
    // Chain-ignited TNT spawned with 10..29 tick fuse (Java 26.3: nextInt(20) + 10)
    assert(tnt_store.items.len == 2 && tnt_store.items[1].alive);
    assert(tnt_store.items[1].fuse_ticks >= combat_sim::TNT_CHAIN_MIN_FUSE && tnt_store.items[1].fuse_ticks <= combat_sim::TNT_CHAIN_MAX_FUSE);
}

fn test_java_26_3_projectile_and_explosion_parity() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 263);
    var pmgr = player::Manager {};
    var mstore = mob::Store {};

    // 1. Air & Water Drag + Y-axis drag applied BEFORE gravity (Java 26.3 AbstractArrow / ThrowableProjectile)
    var phys = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        phys, 999, false, combat_sim::PROJ_ARROW,
        0.0, 20.0, 0.0, 1.0, 0.0, 0.0, 2.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::spawn_projectile_kind(
        phys, 999, false, combat_sim::PROJ_SNOWBALL,
        0.0, 20.0, 4.0, 1.0, 0.0, 0.0, 0.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::tick_projectiles_full(phys, w, pmgr, mstore);
    assert(abs(phys.items[0].vx - 0.99) < 1e-9);
    assert(abs(phys.items[0].vy - (-0.05)) < 1e-9);
    assert(abs(phys.items[1].vx - 0.99) < 1e-9);
    assert(abs(phys.items[1].vy - (-0.03)) < 1e-9);
    let _ = combat_sim::tick_projectiles_full(phys, w, pmgr, mstore);
    // Tick 2 proves Y-axis drag (0.99) is applied BEFORE subtracting gravity!
    assert(abs(phys.items[0].vx - 0.9801) < 1e-9);
    assert(abs(phys.items[0].vy - (-0.05 * 0.99 - 0.05)) < 1e-9);
    assert(abs(phys.items[1].vy - (-0.03 * 0.99 - 0.03)) < 1e-9);

    // Water drag per projectile kind: Arrow=0.6, Trident=0.99, Snowball=0.8
    assert(abs(combat_sim::water_drag_for_kind(combat_sim::PROJ_ARROW) - 0.6) < 1e-9);
    assert(abs(combat_sim::water_drag_for_kind(combat_sim::PROJ_SPECTRAL_ARROW) - 0.6) < 1e-9);
    assert(abs(combat_sim::water_drag_for_kind(combat_sim::PROJ_TRIDENT) - 0.99) < 1e-9);
    assert(abs(combat_sim::water_drag_for_kind(combat_sim::PROJ_SNOWBALL) - 0.8) < 1e-9);
    assert(abs(combat_sim::water_drag_for_kind(combat_sim::PROJ_EGG) - 0.8) < 1e-9);
    assert(abs(combat_sim::water_drag_for_kind(combat_sim::PROJ_SPLASH_POTION) - 0.8) < 1e-9);
    for wx in 10..15 {
        for wz in 0..8 {
            world::set_block(w, wx as i32, 20, wz as i32, blocks::WATER);
        }
    }
    var wphys = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        wphys, 999, false, combat_sim::PROJ_ARROW,
        10.5, 20.5, 1.5, 1.0, 0.0, 0.0, 2.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::spawn_projectile_kind(
        wphys, 999, false, combat_sim::PROJ_TRIDENT,
        10.5, 20.5, 3.5, 1.0, 0.0, 0.0, 8.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::spawn_projectile_kind(
        wphys, 999, false, combat_sim::PROJ_SNOWBALL,
        10.5, 20.5, 5.5, 1.0, 0.0, 0.0, 0.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::tick_projectiles_full(wphys, w, pmgr, mstore);
    assert(abs(wphys.items[0].vx - 0.6) < 1e-9);
    assert(abs(wphys.items[1].vx - 0.99) < 1e-9);
    assert(abs(wphys.items[2].vx - 0.8) < 1e-9);

    // 2. Bow launch speed, Power enchantment, velocity damage & crit roll bounds
    assert(combat_sim::bow_launch_speed(2) == 0.0);
    assert(abs(combat_sim::bow_launch_speed(20) - 3.0) < 1e-9);
    assert(abs(combat_sim::arrow_base_damage(0) - 2.0) < 1e-9);
    assert(abs(combat_sim::arrow_base_damage(1) - 3.0) < 1e-9);
    assert(abs(combat_sim::arrow_base_damage(5) - 5.0) < 1e-9);
    let lo_un, hi_un = combat_sim::arrow_crit_damage_bounds(2.0, 3.0);
    assert(lo_un == 6 && hi_un == 10);
    let lo_p5, hi_p5 = combat_sim::arrow_crit_damage_bounds(combat_sim::arrow_base_damage(5), 3.0);
    assert(lo_p5 == 15 && hi_p5 == 23);
    assert(abs(combat_sim::arrow_impact_damage(2.0, 3.0, false, 99) - 6.0) < 1e-9);
    assert(abs(combat_sim::arrow_impact_damage(2.0, 3.0, true, 0) - 6.0) < 1e-9);
    assert(abs(combat_sim::arrow_impact_damage(2.0, 3.0, true, 4) - 10.0) < 1e-9);
    var r_crit = rng { 263 };
    for _ in 64 {
        let d = combat_sim::arrow_impact_damage_rng(2.0, 3.0, true, r_crit);
        assert(d >= 6.0 && d <= 10.0);
    }

    // 3. Shield-disable cooldown, Piercing shield bypass & multi-target penetration, Punch & Flame, Creative guard
    var cpmgr = player::Manager {};
    let shield_id = item::id_by_name("minecraft:shield");
    let p_dis = player::spawn_player(cpmgr, "DisabledShield", version::Edition.Java, 4.0, 4.0, 20.0, 0);
    cpmgr.players[p_dis].inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: shield_id, count: 1 };
    cpmgr.players[p_dis].sneaking = true;
    cpmgr.players[p_dis].shield_disable_ticks = 100;

    let p_pierce1 = player::spawn_player(cpmgr, "PierceShield", version::Edition.Java, 4.0, 4.0, 24.0, 0);
    cpmgr.players[p_pierce1].inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: shield_id, count: 1 };
    cpmgr.players[p_pierce1].sneaking = true;
    let p_pierce2 = player::spawn_player(cpmgr, "PierceBack1", version::Edition.Java, 6.0, 4.0, 24.0, 0);
    let p_pierce3 = player::spawn_player(cpmgr, "PierceBack2", version::Edition.Java, 8.0, 4.0, 24.0, 0);
    let p_pierce4 = player::spawn_player(cpmgr, "PierceBack3", version::Edition.Java, 10.0, 4.0, 24.0, 0);
    let p_creative = player::spawn_player(cpmgr, "CreativeTarget", version::Edition.Java, 4.0, 4.0, 28.0, 1);

    var cpstore = combat_sim::ProjectileStore {};
    // 3a. Disabled shield cannot block arrow; Punch II + Flame apply exact knockback & 100t burn
    let _ = combat_sim::spawn_projectile_kind(
        cpstore, 999, false, combat_sim::PROJ_ARROW,
        2.0, 4.9, 20.0, 1.5, 0.0, 0.0, 5.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    cpstore.items[0].punch_level = 2;
    cpstore.items[0].flame = true;
    // 3b. Piercing II arrow bypasses active shield and hits 3 players (stops before 4th)
    let _ = combat_sim::spawn_projectile_kind(
        cpstore, 999, false, combat_sim::PROJ_ARROW,
        2.0, 4.9, 24.0, 2.0, 0.0, 0.0, 4.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    cpstore.items[1].pierce_level = 2;
    // 3c. Arrow hitting Creative player deals 0 damage and 0 knockback
    let _ = combat_sim::spawn_projectile_kind(
        cpstore, 999, false, combat_sim::PROJ_ARROW,
        2.0, 4.9, 28.0, 1.5, 0.0, 0.0, 6.0, 0.0, player::EFFECT_NONE, 0, 0,
    );

    for _ in 6 {
        let _ = combat_sim::tick_projectiles_full(cpstore, w, cpmgr, mstore);
    }
    assert(cpmgr.players[p_dis].health == 15.0 && !cpmgr.players[p_dis].pending_shield_block);
    assert(abs(cpmgr.players[p_dis].pending_kb_x - 1.6) < 1e-6); // 0.4 base + 2 * 0.6 Punch II
    assert(cpmgr.players[p_dis].on_fire && cpmgr.players[p_dis].fire_ticks == combat_sim::FLAME_BURN_TICKS);

    assert(cpmgr.players[p_pierce1].health == 16.0 && !cpmgr.players[p_pierce1].pending_shield_block);
    assert(cpmgr.players[p_pierce2].health == 16.0);
    assert(cpmgr.players[p_pierce3].health == 16.0);
    assert(cpmgr.players[p_pierce4].health == 20.0); // Piercing II caps at 3 targets (pierce_level + 1)
    assert(!cpstore.items[1].alive);

    assert(cpmgr.players[p_creative].health == 20.0 && cpmgr.players[p_creative].push_vx == 0.0);

    // 4. Java 26.3 Explosion damage formula, difficulty scaling, Blast Protection KB, and 3-phase shielding
    assert(abs((combat_sim::compute_explosion_damage(4.0, 0.0) as f64) - 57.0) < 1e-6);
    assert(combat_sim::compute_explosion_damage(4.0, 8.0) == 0.0);
    assert(abs((combat_sim::compute_explosion_damage_with_exposure(4.0, 0.0, 0.5) as f64) - 22.0) < 1e-6);
    assert(combat_sim::scale_explosion_damage_for_difficulty(57.0, 0) == 0.0);
    assert(abs(combat_sim::scale_explosion_damage_for_difficulty(57.0, 1) - 29.5) < 1e-6);
    assert(abs(combat_sim::scale_explosion_damage_for_difficulty(57.0, 2) - 57.0) < 1e-6);
    assert(abs(combat_sim::scale_explosion_damage_for_difficulty(57.0, 3) - 85.5) < 1e-6);
    assert(abs(combat_sim::explosion_knockback_scale(0) - 1.0) < 1e-9);
    assert(abs(combat_sim::explosion_knockback_scale(8) - 0.4) < 1e-9);
    assert(abs(combat_sim::explosion_knockback_scale(14) - 0.0) < 1e-9);
    assert(combat_sim::TNT_CHAIN_MIN_FUSE == 10 && combat_sim::TNT_CHAIN_MAX_FUSE == 29);

    // 3-phase explosion parity: a destructible stone wall shields the player during Phase 2 (hurtEntities)
    // even though the wall itself is broken in Phase 3 (interactWithBlocks).
    var epmgr = player::Manager {};
    let p_wall = player::spawn_player(epmgr, "BehindStone", version::Edition.Java, 60.5, 4.0, 60.5, 0);
    for wy in 4..7 {
        for wz in 58..63 {
            world::set_block(w, 62, wy as i32, wz as i32, blocks::DIRT);
        }
    }
    var emobs = mob::Store {};
    let eres = combat_sim::explode_detailed(w, epmgr, emobs, 63.5, 4.5, 60.5, 4.0, true);
    assert(eres.destroyed > 0);
    assert(world::get_block(w, 62, 4, 60) == blocks::AIR); // Dirt wall WAS destroyed in Phase 3
    assert(epmgr.players[p_wall].health == 20.0);          // Player behind wall took ZERO damage in Phase 2!
    assert(epmgr.players[p_wall].push_vx == 0.0);
}

fn test_minecart_rail_placement_physics_mount_and_break() {
    assert(minecart::is_minecart_item("minecraft:minecart"));
    assert(minecart::is_minecart_item("minecraft:chest_minecart"));
    assert(minecart::is_minecart_item("minecraft:furnace_minecart"));
    assert(minecart::is_minecart_item("minecraft:tnt_minecart"));
    assert(minecart::is_minecart_item("minecraft:hopper_minecart"));
    assert(!minecart::is_minecart_item("minecraft:oak_boat"));

    assert(minecart::is_rail_block("minecraft:rail"));
    assert(minecart::is_rail_block("minecraft:powered_rail"));
    assert(minecart::is_rail_block("minecraft:detector_rail"));
    assert(minecart::is_rail_block("minecraft:activator_rail"));
    assert(!minecart::is_rail_block("minecraft:stone"));

    var w = world::World {};
    world::init(w, config::default_config().world, 424242);
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "Rider", version::Edition.Java, 5.5, 64.0, 5.5, 0);
    var dstore = drops::Store {};
    var mstore = minecart::Store {};

    // Non-rail block rejects minecart placement
    world::set_block(w, 10, 64, 10, blocks::STONE);
    assert(minecart::place_on_rail(mstore, w, 10, 64, 10, "minecraft:minecart") == -1);

    // Flat rail spawns minecart at (bx + 0.5, by + 0.0625, bz + 0.5)
    let flat_rail = blocks::id_by_state_str("minecraft:rail[shape=north_south,waterlogged=false]");
    assert(flat_rail >= 0);
    world::set_block(w, 10, 65, 10, flat_rail as u16);
    world::set_block(w, 10, 65, 11, flat_rail as u16);
    let cid = minecart::place_on_rail(mstore, w, 10, 65, 10, "minecraft:minecart");
    assert(cid >= 80000);
    let cidx = minecart::find_by_id(mstore, cid);
    assert(cidx >= 0);
    assert(abs(mstore.items[cidx].x - 10.5) < 0.001);
    assert(abs(mstore.items[cidx].y - 65.0625) < 0.001);
    assert(abs(mstore.items[cidx].z - 10.5) < 0.001);

    // Ascending rail spawns minecart at by + 0.5
    let asc_rail = blocks::id_by_state_str("minecraft:rail[shape=ascending_east,waterlogged=false]");
    assert(asc_rail >= 0);
    world::set_block(w, 12, 65, 10, asc_rail as u16);
    let cid_asc = minecart::place_on_rail(mstore, w, 12, 65, 10, "minecraft:chest_minecart");
    assert(cid_asc > cid);
    let aidx = minecart::find_by_id(mstore, cid_asc);
    assert(abs(mstore.items[aidx].y - 65.5) < 0.001);

    // Regular minecart can be mounted and dismounted; chest minecart cannot be mounted
    assert(!minecart::mount_player(mstore, cid_asc, pmgr.players[pidx]));
    assert(minecart::mount_player(mstore, cid, pmgr.players[pidx]));
    assert(pmgr.players[pidx].riding_entity_id == cid);
    assert(mstore.items[cidx].rider_entity_id == pmgr.players[pidx].entity_id);
    assert(minecart::dismount_player(mstore, pmgr.players[pidx]) == cid);
    assert(pmgr.players[pidx].riding_entity_id == -1);

    // Powered rail accelerates when powered=true and brakes when powered=false
    let pr_on = blocks::id_by_state_str("minecraft:powered_rail[powered=true,shape=north_south,waterlogged=false]");
    let pr_off = blocks::id_by_state_str("minecraft:powered_rail[powered=false,shape=north_south,waterlogged=false]");
    assert(pr_on >= 0 && pr_off >= 0);
    world::set_block(w, 10, 65, 10, pr_on as u16);
    mstore.items[cidx].vz = 0.05;
    minecart::tick_all(mstore, w, pmgr);
    assert(mstore.items[cidx].vz > 0.09);

    world::set_block(w, 10, 65, 10, pr_off as u16);
    mstore.items[cidx].z = 10.5;
    mstore.items[cidx].vz = 0.2;
    minecart::tick_all(mstore, w, pmgr);
    assert(mstore.items[cidx].vz < 0.12);

    // Survival breaking accumulates damage and spawns item drop; Creative breaks instantly with no drop
    let hit1, brk1 = minecart::attack_minecart(mstore, cid, 1.0, false, dstore, pmgr);
    assert(hit1 && !brk1);
    let hit2, brk2 = minecart::attack_minecart(mstore, cid, 4.0, false, dstore, pmgr);
    assert(hit2 && brk2 && !mstore.items[cidx].alive);
    assert(dstore.items.len == 1);

    let hit_c, brk_c = minecart::attack_minecart(mstore, cid_asc, 1.0, true, dstore, pmgr);
    assert(hit_c && brk_c && !mstore.items[aidx].alive);
    assert(dstore.items.len == 1); // no extra drop in Creative
}

fn test_w13_p10_status_effect_parity() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "W13EffBot", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let p .= pmgr.players[idx];

    // 1. Instant Health / Instant Damage amp >= 5 scaling (4 << 5 = 128, 6 << 5 = 192)
    p.max_health = 200.0;
    p.health = 10.0;
    assert(player::apply_effect(p, player::EFFECT_INSTANT_HEALTH, 5, 1));
    assert(abs((p.health as f64) - 138.0) < 0.01);
    p.health = 200.0;
    assert(player::apply_effect(p, player::EFFECT_INSTANT_DAMAGE, 5, 1));
    assert(abs((p.health as f64) - 8.0) < 0.01);
    p.max_health = 20.0;
    p.health = 20.0;

    // 2. Non-downgrading effect merge (MobEffectInstance.update parity)
    assert(player::apply_effect(p, player::EFFECT_SPEED, 1, 200));
    assert(!player::apply_effect(p, player::EFFECT_SPEED, 0, 600));
    assert(player::effect_amplifier(p, player::EFFECT_SPEED) == 1);
    assert(!player::apply_effect(p, player::EFFECT_SPEED, 1, 100));
    assert(player::apply_effect(p, player::EFFECT_SPEED, 1, 400));
    assert(player::apply_effect(p, player::EFFECT_SPEED, 2, 50));
    assert(player::effect_amplifier(p, player::EFFECT_SPEED) == 2);

    // 3. Absorption shield does not shrink when a weaker absorption is applied
    assert(player::apply_effect(p, player::EFFECT_ABSORPTION, 1, 200)); // 8 HP
    assert(abs((p.absorption as f64) - 8.0) < 0.01);
    assert(!player::apply_effect(p, player::EFFECT_ABSORPTION, 0, 400));
    assert(abs((p.absorption as f64) - 8.0) < 0.01);
    player::clear_effects(p);

    // 4. Poison & Wither respect Resistance (amp 4 = Resistance V -> 100% reduction)
    p.health = 20.0;
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 4, 200));
    assert(player::apply_effect(p, player::EFFECT_POISON, 1, 48));
    assert(player::apply_effect(p, player::EFFECT_WITHER, 1, 40));
    for _ in 40 { player::tick_all_with_rules(pmgr, 2, false); }
    assert(p.alive && abs((p.health as f64) - 20.0) < 0.01);

    // Resistance II (amp 1 -> 40% reduction): Wither deals 0.6 HP per 40t tick
    player::clear_effects(p);
    p.health = 10.0;
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 1, 100));
    assert(player::apply_effect(p, player::EFFECT_WITHER, 0, 40));
    player::tick_all_with_rules(pmgr, 2, false);
    assert(abs((p.health as f64) - 9.4) < 0.02);

    // 5. finalize_player_death cleanly empties p.effects
    player::finalize_player_death(p);
    assert(!p.alive && p.effects.len == 0);
}

fn test_w13b_09_effect_opts_and_potions() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "PotionTester", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let p .= pmgr.players[idx];

    // 1. Infinite status effect with hideParticles (show_particles = false, duration_ticks = -1)
    assert(player::apply_effect_opts(p, player::EFFECT_SPEED, 1, player::EFFECT_DURATION_INFINITE, false, true));
    assert(player::has_effect(p, player::EFFECT_SPEED));
    assert(player::effect_amplifier(p, player::EFFECT_SPEED) == 1);
    assert(p.effects.len == 1 && p.effects[0].infinite && !p.effects[0].show_particles && p.effects[0].duration_ticks == -1);

    // Infinite regeneration ticks periodically without expiring
    p.health = 10.0;
    assert(player::apply_effect_opts(p, player::EFFECT_REGEN, 0, player::EFFECT_DURATION_INFINITE, true, true));
    for _ in 60 { player::tick_all_with_rules(pmgr, 2, false); }
    assert(player::has_effect(p, player::EFFECT_SPEED));
    assert(player::has_effect(p, player::EFFECT_REGEN));
    assert(p.health > 10.0);

    // 2. Structured potion_id -> drinkable / lingering (1/4) / tipped-arrow (1/8) Turtle Master (dual-effect)
    let tm_id = container::potion_id_by_name("minecraft:turtle_master");
    assert(tm_id == 19);
    player::clear_effects(p);
    assert(player::apply_potion_effects(p, tm_id as i16, false, false));
    assert(player::effect_amplifier(p, player::EFFECT_SLOWNESS) == 3);
    assert(player::effect_amplifier(p, player::EFFECT_RESISTANCE) == 2);
    assert(p.effects[0].duration_ticks == 400);

    player::clear_effects(p);
    assert(player::apply_potion_effects(p, tm_id as i16, true, false));
    assert(p.effects[0].duration_ticks == 100); // 1/4 lingering scaling

    player::clear_effects(p);
    assert(player::apply_potion_effects(p, tm_id as i16, false, true));
    assert(p.effects[0].duration_ticks == 50); // 1/8 tipped-arrow scaling

    // 3. Thrown splash potion & tipped arrow carrying structured potion_id
    var w = world::World {};
    var wc = config::default_config().world;
    wc.world_type = "superflat";
    world::init(w, wc, 1234);
    let victim_idx = player::spawn_player(pmgr, "ArrowVictim", version::Edition.Java, 5.0, 64.0, 0.0, 0);
    var pstore = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_tipped_arrow(pstore, p.entity_id, 4.5, 65.0, 0.0, 1.0, 0.0, 0.0, 2.0, tm_id as i16);
    let hits = combat_sim::tick_projectiles(pstore, w, pmgr);
    assert(hits >= 1);
    assert(player::effect_amplifier(pmgr.players[victim_idx], player::EFFECT_SLOWNESS) == 3);
    assert(player::effect_amplifier(pmgr.players[victim_idx], player::EFFECT_RESISTANCE) == 2);

    player::clear_effects(pmgr.players[victim_idx]);
    let spd_id = container::potion_id_by_name("minecraft:swiftness");
    let _ = combat_sim::spawn_thrown_potion(pstore, p.entity_id, 5.0, 65.0, 0.0, 0.0, 0.0, spd_id as i16, true);
    let sh = combat_sim::tick_projectiles(pstore, w, pmgr);
    assert(sh >= 1);
    assert(player::has_effect(pmgr.players[victim_idx], player::EFFECT_SPEED));
}

fn test_entity_cramming_threshold_and_damage() {
    // 1. Vanilla Java 26.3 maxEntityCramming defaults & gamerule parity
    assert(spatial::DEFAULT_MAX_ENTITY_CRAMMING == 24);
    assert(abs(spatial::CRAMMING_DAMAGE - 6.0) < 0.001);
    assert(spatial::CRAMMING_CHANCE_DENOM == 4);
    var gr = command::GameRules {};
    assert(gr.max_entity_cramming == spatial::DEFAULT_MAX_ENTITY_CRAMMING);

    // 2. Direct predicate & damage boundary: <= 24 total entities (<= 23 other overlaps) -> 0.0,
    //    > 24 total entities (>= 24 other overlaps) -> 6.0 HP on 1-in-4 RNG hit (rand_mod4 == 0)
    assert(!spatial::should_apply_cramming(0, 24, 0));
    assert(spatial::cramming_damage(0, 24, 0) == 0.0);
    assert(!spatial::should_apply_cramming(23, 24, 0));
    assert(spatial::cramming_damage(23, 24, 0) == 0.0);
    assert(spatial::should_apply_cramming(24, 24, 0));
    assert(abs(spatial::cramming_damage(24, 24, 0) - 6.0) < 0.001);
    assert(spatial::should_apply_cramming(30, 24, 0));
    assert(abs(spatial::cramming_damage(30, 24, 0) - 6.0) < 0.001);

    // Non-zero 1-in-4 RNG rolls must not trigger damage
    assert(!spatial::should_apply_cramming(24, 24, 1));
    assert(!spatial::should_apply_cramming(24, 24, 2));
    assert(!spatial::should_apply_cramming(24, 24, 3));
    assert(spatial::cramming_damage(24, 24, 1) == 0.0);
    assert(spatial::cramming_damage(24, 24, 2) == 0.0);
    assert(spatial::cramming_damage(24, 24, 3) == 0.0);

    // Disabled gamerule (max_cramming <= 0) never applies cramming damage; custom thresholds scale cleanly
    assert(!spatial::should_apply_cramming(50, 0, 0));
    assert(spatial::cramming_damage(50, 0, 0) == 0.0);
    assert(!spatial::should_apply_cramming(50, -1, 0));
    assert(spatial::cramming_damage(50, -1, 0) == 0.0);
    assert(!spatial::should_apply_cramming(4, 5, 0));
    assert(spatial::cramming_damage(4, 5, 0) == 0.0);
    assert(spatial::should_apply_cramming(5, 5, 0));
    assert(abs(spatial::cramming_damage(5, 5, 0) - 6.0) < 0.001);

    // 3. End-to-end CSR spatial overlap counting: 24 stacked entities stay safe (overlaps == 23)
    var bodies:  spatial::Body[>..] = [];
    var next_id: i32                = 1;
    for _ in 24 {
        bodies.push(spatial::Body { id: next_id, x: 10.0, y: 64.0, z: 10.0, radius: 0.3, height: 1.8, dim: 0 });
        next_id += 1;
    }
    spatial::resolve_pushes(bodies);
    for i in bodies.len {
        assert(bodies[i].overlaps == 23);
        assert(!spatial::should_apply_cramming(bodies[i].overlaps, gr.max_entity_cramming, 0));
        assert(spatial::cramming_damage(bodies[i].overlaps, gr.max_entity_cramming, 0) == 0.0);
    }

    // 4. Adding a 25th entity in another dimension does NOT trigger cramming
    bodies.push(spatial::Body { id: next_id, x: 10.0, y: 64.0, z: 10.0, radius: 0.3, height: 1.8, dim: 1 });
    spatial::resolve_pushes(bodies);
    for i in 24 {
        assert(bodies[i].overlaps == 23);
        assert(spatial::cramming_damage(bodies[i].overlaps, gr.max_entity_cramming, 0) == 0.0);
    }
    assert(bodies[24].overlaps == 0);

    // 5. Moving the 25th entity to dim 0 but vertically above (y=66.0 >= 64.0 + 1.8) does NOT trigger cramming
    bodies[24].dim = 0;
    bodies[24].y = 66.0;
    spatial::resolve_pushes(bodies);
    for i in 24 {
        assert(bodies[i].overlaps == 23);
        assert(spatial::cramming_damage(bodies[i].overlaps, gr.max_entity_cramming, 0) == 0.0);
    }
    assert(bodies[24].overlaps == 0);

    // 6. Moving the 25th entity into the same AABB (> 24 total entities) triggers 6.0 HP cramming damage
    bodies[24].y = 64.0;
    spatial::resolve_pushes(bodies);
    for i in bodies.len {
        assert(bodies[i].overlaps == 24);
        assert(spatial::should_apply_cramming(bodies[i].overlaps, gr.max_entity_cramming, 0));
        assert(abs(spatial::cramming_damage(bodies[i].overlaps, gr.max_entity_cramming, 0) - 6.0) < 0.001);
        assert(spatial::cramming_damage(bodies[i].overlaps, gr.max_entity_cramming, 1) == 0.0);
    }
}

fn test_entity_pose_hitbox_and_eye_height() {
    // 1. Canonical Java 26.3 Pose enum count & names
    assert(sound::POSE_COUNT == 18);
    assert(sound::pose_name(sound::ENTITY_POSE_STANDING) == "standing");
    assert(sound::pose_name(sound::ENTITY_POSE_FALL_FLYING) == "fall_flying");
    assert(sound::pose_name(sound::ENTITY_POSE_SLEEPING) == "sleeping");
    assert(sound::pose_name(sound::ENTITY_POSE_SWIMMING) == "swimming");
    assert(sound::pose_name(sound::ENTITY_POSE_SPIN_ATTACK) == "spin_attack");
    assert(sound::pose_name(sound::ENTITY_POSE_CROUCHING) == "crouching");
    assert(sound::pose_name(sound::ENTITY_POSE_DYING) == "dying");
    assert(sound::pose_name(sound::ENTITY_POSE_INHALING) == "inhaling");
    assert(sound::pose_name(99) == "other");

    // 2. Vanilla Player.POSES hitbox (width, height) & eye_height table
    let d_stand = sound::player_pose_dimensions(sound::ENTITY_POSE_STANDING);
    assert(abs(d_stand.width - 0.6) < 0.001 && abs(d_stand.height - 1.8) < 0.001 && abs(d_stand.eye_height - 1.62) < 0.001);

    let d_crouch = sound::player_pose_dimensions(sound::ENTITY_POSE_CROUCHING);
    assert(abs(d_crouch.width - 0.6) < 0.001 && abs(d_crouch.height - 1.5) < 0.001 && abs(d_crouch.eye_height - 1.27) < 0.001);

    let d_swim = sound::player_pose_dimensions(sound::ENTITY_POSE_SWIMMING);
    assert(abs(d_swim.width - 0.6) < 0.001 && abs(d_swim.height - 0.6) < 0.001 && abs(d_swim.eye_height - 0.4) < 0.001);

    let d_glide = sound::player_pose_dimensions(sound::ENTITY_POSE_FALL_FLYING);
    assert(abs(d_glide.width - 0.6) < 0.001 && abs(d_glide.height - 0.6) < 0.001 && abs(d_glide.eye_height - 0.4) < 0.001);

    let d_spin = sound::player_pose_dimensions(sound::ENTITY_POSE_SPIN_ATTACK);
    assert(abs(d_spin.width - 0.6) < 0.001 && abs(d_spin.height - 0.6) < 0.001 && abs(d_spin.eye_height - 0.4) < 0.001);

    let d_sleep = sound::player_pose_dimensions(sound::ENTITY_POSE_SLEEPING);
    assert(abs(d_sleep.width - 0.2) < 0.001 && abs(d_sleep.height - 0.2) < 0.001 && abs(d_sleep.eye_height - 0.2) < 0.001);

    let d_dying = sound::player_pose_dimensions(sound::ENTITY_POSE_DYING);
    assert(abs(d_dying.width - 0.2) < 0.001 && abs(d_dying.height - 0.2) < 0.001 && abs(d_dying.eye_height - 1.62) < 0.001);

    let d_fallback = sound::player_pose_dimensions(sound::ENTITY_POSE_SITTING);
    assert(abs(d_fallback.width - 0.6) < 0.001 && abs(d_fallback.height - 1.8) < 0.001 && abs(d_fallback.eye_height - 1.62) < 0.001);

    // 3. Spatial & combat_sim pose-height helpers and priority precedence
    assert(abs(spatial::PLAYER_HITBOX_WIDTH - 0.6) < 0.001);
    assert(abs(spatial::PLAYER_HEIGHT_STANDING - 1.8) < 0.001);
    assert(abs(spatial::PLAYER_HEIGHT_SNEAKING - 1.5) < 0.001);
    assert(abs(spatial::PLAYER_HEIGHT_SWIMMING - 0.6) < 0.001);
    assert(abs(spatial::PLAYER_HEIGHT_SLEEPING - 0.2) < 0.001);
    assert(abs(combat_sim::PLAYER_EYE_HEIGHT - 1.62) < 0.001);
    assert(abs(combat_sim::PLAYER_SNEAK_EYE_Y - 1.27) < 0.001);

    assert(abs(spatial::player_pose_height(false, false, false, false) - 1.8) < 0.001);
    assert(abs(spatial::player_pose_height(true, false, false, false) - 1.5) < 0.001);
    assert(abs(spatial::player_pose_height(false, true, false, false) - 0.6) < 0.001);
    assert(abs(spatial::player_pose_height(false, false, true, false) - 0.6) < 0.001);
    assert(abs(spatial::player_pose_height(false, false, false, true) - 0.2) < 0.001);
    // Priority: sleeping > swimming/elytra > sneaking > standing
    assert(abs(spatial::player_pose_height(true, true, true, true) - 0.2) < 0.001);
    assert(abs(spatial::player_pose_height(true, true, false, false) - 0.6) < 0.001);
    assert(abs(spatial::player_pose_height(true, false, true, false) - 0.6) < 0.001);

    var pmgr = player::Manager {};
    let p0 = player::spawn_player(pmgr, "PoseLower", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let p1 = player::spawn_player(pmgr, "PoseUpper", version::Edition.Java, 0.1, 65.6, 0.0, 0);
    pmgr.players[p0].on_ground = true;
    pmgr.players[p1].on_ground = true;

    assert(abs(combat_sim::player_pose_height(pmgr.players[p0]) - 1.8) < 0.001);
    pmgr.players[p0].sneaking = true;
    assert(abs(combat_sim::player_pose_height(pmgr.players[p0]) - 1.5) < 0.001);
    pmgr.players[p0].swimming = true;
    assert(abs(combat_sim::player_pose_height(pmgr.players[p0]) - 0.6) < 0.001);
    pmgr.players[p0].swimming = false;
    pmgr.players[p0].elytra_flying = true;
    assert(abs(combat_sim::player_pose_height(pmgr.players[p0]) - 0.6) < 0.001);
    pmgr.players[p0].sleeping = true;
    assert(abs(combat_sim::player_pose_height(pmgr.players[p0]) - 0.2) < 0.001);
    pmgr.players[p0].sleeping = false;
    pmgr.players[p0].elytra_flying = false;
    pmgr.players[p0].sneaking = false;

    // 4. Vertical AABB push regression with pose height transitions
    // Standing (top=65.8 > 65.6) overlaps and pushes; sneaking (top=65.5 <= 65.6) clears vertically
    assert(spatial::resolve_player_pushes(pmgr).len == 2);
    pmgr.players[p0].sneaking = true;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);

    // Upper player at y=64.7: sneaking (top=65.5 > 64.7) overlaps; swimming & elytra (top=64.6 <= 64.7) clear
    pmgr.players[p1].y = 64.7;
    assert(spatial::resolve_player_pushes(pmgr).len == 2);
    pmgr.players[p0].swimming = true;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);
    pmgr.players[p0].swimming = false;
    pmgr.players[p0].elytra_flying = true;
    assert(spatial::resolve_player_pushes(pmgr).len == 0);
}
