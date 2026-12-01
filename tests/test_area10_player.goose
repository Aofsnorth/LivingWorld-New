// Area 10 deterministic unit tests: Java 26.3 combat, hunger, vitals,
// all 40 mob_effect registry entries, straw_bed sleep/respawn, projectiles & explosions.

import std;
import os;
import math;
import binary;
import lw from "../src";
import lw.core.version;
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.combat;
import lw.gameplay.anticheat;
import lw.gameplay.container;
import lw.world.world;
import lw.world.hunger;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.drops;
import lw.entity.combat_sim;
import lw.protocol.codec;
import lw.protocol.java_packets;
import lw.protocol.java.types;
import lw.protocol.java.handshake;
import lw.protocol.java.play_world;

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
    // Exhaustion threshold 4.0 -> drains 1 saturation first, then 1 food
    var hs = hunger::HungerState { food: 20, saturation: 1.0, exhaustion: 0.0 };
    hunger::add_exhaustion(hs, 4.0);
    let r1 = hunger::tick(hs, 20.0, 20.0, 2);
    assert(r1.changed && abs(hs.saturation) < 0.001 && hs.food == 20 && abs(hs.exhaustion) < 0.001);

    hunger::add_exhaustion(hs, 4.0);
    let r2 = hunger::tick(hs, 20.0, 20.0, 2);
    assert(r2.changed && hs.food == 19);

    // Fast regen when food == 20 && saturation > 0 (every 10 ticks)
    var fast_hs = hunger::HungerState { food: 20, saturation: 5.0 };
    var fast_healed: f32 = 0.0;
    for _ in 10 {
        fast_healed += hunger::tick(fast_hs, 16.0, 20.0, 2).health_delta;
    }
    assert(abs(fast_healed - 1.0) < 0.001);

    // Normal regen when food == 18 && saturation == 0 (every 80 ticks)
    var slow_hs = hunger::HungerState { food: 18, saturation: 0.0 };
    var slow_healed: f32 = 0.0;
    for _ in 80 {
        slow_healed += hunger::tick(slow_hs, 16.0, 20.0, 2).health_delta;
    }
    assert(abs(slow_healed - 1.0) < 0.001);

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
    assert(abs(br_80 - 1.0) < 0.001);

    // Starvation caps: Easy=10 HP, Normal=1 HP, Hard=0 HP
    var easy_hs = hunger::HungerState { food: 0, saturation: 0.0 };
    var easy_dmg: f32 = 0.0;
    for _ in 80 { easy_dmg += hunger::tick(easy_hs, 10.0, 20.0, 1).health_delta; }
    assert(easy_dmg == 0.0); // capped at 10 HP on Easy

    var norm_hs = hunger::HungerState { food: 0, saturation: 0.0 };
    var norm_dmg: f32 = 0.0;
    for _ in 80 { norm_dmg += hunger::tick(norm_hs, 1.0, 20.0, 2).health_delta; }
    assert(norm_dmg == 0.0); // capped at 1 HP on Normal

    var hard_hs = hunger::HungerState { food: 0, saturation: 0.0 };
    var hard_dmg: f32 = 0.0;
    for _ in 50 { hard_dmg += hunger::tick(hard_hs, 1.0, 20.0, 3).health_delta; }
    assert(abs(hard_dmg + 1.0) < 0.001); // lethal down to 0 HP on Hard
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
    world::set_block(w, 0, 64, 0, blocks::WATER);
    world::set_block(w, 0, 65, 0, blocks::WATER);
    pmgr.players[idx].air_supply = player::MAX_AIR_SUPPLY;
    pmgr.players[idx].health = 20.0;
    for _ in 300 {
        let _ = player::tick_player_environment(pmgr.players[idx], w);
    }
    assert(pmgr.players[idx].air_supply == 0);
    assert(pmgr.players[idx].health == 20.0);
    for _ in 20 {
        let _ = player::tick_player_environment(pmgr.players[idx], w);
    }
    assert(abs(pmgr.players[idx].health - 18.0) < 0.001);

    // Breath of the Nautilus prevents drowning underwater
    assert(player::apply_effect(pmgr.players[idx], player::EFFECT_BREATH_OF_THE_NAUTILUS, 0, 100));
    let hp_before = pmgr.players[idx].health;
    for _ in 25 {
        let _ = player::tick_player_environment(pmgr.players[idx], w);
    }
    assert(pmgr.players[idx].health == hp_before);

    // Straw bed sleep, respawn point, and Java 26.3 times_slept_in_straw_bed stat
    let straw_bed_id = blocks::id_by_name("minecraft:straw_bed");
    assert(straw_bed_id != blocks::AIR);
    assert(player::is_straw_bed_block(straw_bed_id));
    // Daytime click sets respawn point without sleeping
    assert(!player::start_sleep(pmgr.players[idx], 10, 64, 12, straw_bed_id, false));
    assert(pmgr.players[idx].has_respawn_point);
    assert(abs(pmgr.players[idx].respawn_x - 10.5) < 0.001);
    assert(pmgr.players[idx].times_slept_in_straw_bed == 0);
    // Nighttime sleep increments times_slept_in_straw_bed
    assert(player::start_sleep(pmgr.players[idx], 10, 64, 12, straw_bed_id, true));
    assert(pmgr.players[idx].sleeping && pmgr.players[idx].sleeping_in_straw_bed);
    assert(pmgr.players[idx].times_slept_in_straw_bed == 1);
    player::wake_up(pmgr.players[idx]);
    assert(!pmgr.players[idx].sleeping);
    player::respawn_at_spawn_or_bed(pmgr.players[idx], 0.0, 64.0, 0.0);
    assert(abs(pmgr.players[idx].x - 10.5) < 0.001 && abs(pmgr.players[idx].z - 12.5) < 0.001);
}

fn test_projectiles_and_explosions() {
    var w = world::World { seed: 99 };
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

fn run_all() {
    test_attack_cooldown_and_combat_formulas();
    test_hunger_and_starvation_parity();
    test_status_effects_26_3_registry();
    test_vitals_drowning_fall_straw_bed_and_iframes();
    test_projectiles_and_explosions();
    test_java_accept_teleportation_and_move_no_snapback();
    test_pl2_collision_stepup_suffocation_and_push();
    print("[PASS] test_area10_player");
}

fn main() {
    run_all();
}
