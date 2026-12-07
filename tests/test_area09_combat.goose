// Deterministic unit tests for Java 26.3 vanilla combat damage pipeline formulas
// in src/gameplay/combat/damage.goose and projectile kinds (W14-05).

import std;
import math;
import lw from "../src";
import lw.core.version;
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.combat;
import lw.gameplay.anticheat;
import lw.world.world;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.combat_sim;

fn approx_f64(a: f64, b: f64) -> bool {
    return abs(a - b) < 0.000001;
}

fn test_critical_hit_multiplier() {
    assert(approx_f64(combat::critical(8.0), 12.0));
    assert(approx_f64(combat::critical(7.0), 10.5));
    assert(approx_f64(combat::critical(0.0), 0.0));
    assert(approx_f64(combat::critical(-4.0), 0.0));
    assert(combat::is_critical_hit(true, false, false, false));
    assert(!combat::is_critical_hit(false, false, false, false));
    assert(!combat::is_critical_hit(true, true, false, false));
    assert(!combat::is_critical_hit(true, false, true, false));
    assert(!combat::is_critical_hit(true, false, false, true));
}

fn test_armor_and_toughness_formula() {
    // Zero armor
    assert(approx_f64(combat::after_armor(10.0, 0.0, 0.0), 10.0));
    // Non-positive damage returns 0.0
    assert(approx_f64(combat::after_armor(0.0, 20.0, 8.0), 0.0));
    assert(approx_f64(combat::after_armor(-5.0, 20.0, 8.0), 0.0));

    // Full Iron (def=15, tough=0): dmg=10 -> max(3, 15 - 40/8) = 10 -> 10 * (1 - 10/25) = 6.0
    assert(approx_f64(combat::after_armor(10.0, 15.0, 0.0), 6.0));
    // Full Iron high damage (floor defense/5 = 3.0): dmg=40 -> 40 * (1 - 3/25) = 35.2
    assert(approx_f64(combat::after_armor(40.0, 15.0, 0.0), 35.2));

    // Full Diamond (def=20, tough=8): dmg=10 -> max(4, 20 - 40/16) = 17.5 -> 10 * (1 - 17.5/25) = 3.0
    assert(approx_f64(combat::after_armor(10.0, 20.0, 8.0), 3.0));
    // Full Diamond high damage (floor defense/5 = 4.0): dmg=100 -> 100 * (1 - 4/25) = 84.0
    assert(approx_f64(combat::after_armor(100.0, 20.0, 8.0), 84.0));

    // Full Netherite (def=20, tough=12): dmg=10 -> max(4, 20 - 40/20) = 18.0 -> 10 * (1 - 18/25) = 2.8
    assert(approx_f64(combat::after_armor(10.0, 20.0, 12.0), 2.8));

    // Over-capped defense (def=30, tough=20): min(20, max(6, 30 - 4*5/28)) = 20 -> 5 * (1 - 20/25) = 1.0
    assert(approx_f64(combat::after_armor(5.0, 30.0, 20.0), 1.0));

    // Negative toughness is clamped to 0.0 (avoids divide-by-zero at -8.0)
    assert(approx_f64(combat::after_armor(10.0, 15.0, -8.0), 6.0));
}

fn test_resistance_formula() {
    assert(approx_f64(combat::after_resistance(10.0, 0), 10.0));
    assert(approx_f64(combat::after_resistance(10.0, 1), 8.0));
    assert(approx_f64(combat::after_resistance(10.0, 2), 6.0));
    assert(approx_f64(combat::after_resistance(10.0, 3), 4.0));
    assert(approx_f64(combat::after_resistance(10.0, 4), 2.0));
    assert(approx_f64(combat::after_resistance(10.0, 5), 0.0));
    assert(approx_f64(combat::after_resistance(10.0, 6), 0.0));
    // Non-positive damage guard
    assert(approx_f64(combat::after_resistance(0.0, 0), 0.0));
    assert(approx_f64(combat::after_resistance(-5.0, 0), 0.0));
    assert(approx_f64(combat::after_resistance(-5.0, 1), 0.0));
}

fn test_protection_epf_formula() {
    assert(approx_f64(combat::after_protection(10.0, -2), 10.0));
    assert(approx_f64(combat::after_protection(10.0, 0), 10.0));
    assert(approx_f64(combat::after_protection(10.0, 4), 8.4));
    assert(approx_f64(combat::after_protection(10.0, 16), 3.6));
    assert(approx_f64(combat::after_protection(10.0, 20), 2.0));
    // Capped at EPF 20 (80% max reduction)
    assert(approx_f64(combat::after_protection(10.0, 25), 2.0));
    assert(approx_f64(combat::after_protection(-3.0, 10), 0.0));
}

fn test_full_java263_damage_pipeline() {
    // 1. Critical hit (1.5x) MUST apply BEFORE armor (nonlinear toughness formula):
    //    base=10, crit -> 15; Diamond (def=20, tough=8):
    //    eff_def = max(4, 20 - 4*15/16) = 16.25 -> 15 * (1 - 16.25/25) = 15 * 0.35 = 5.25
    //    (If crit were applied after armor: 3.0 * 1.5 = 4.5 != 5.25)
    let crit_diamond = combat::resolve_damage(10.0, true, 20.0, 8.0, 0);
    assert(approx_f64(crit_diamond, 5.25));

    // 2. Full pipeline: crit -> armor -> Resistance II (0.6x) -> Protection EPF 16 (1 - 16/25 = 0.36x)
    //    5.25 * 0.6 * 0.36 = 1.134
    let full_epf16 = combat::resolve_damage_with_epf(10.0, true, 20.0, 8.0, 16, 2);
    assert(approx_f64(full_epf16, 1.134));

    // 3. Protection EPF cap at 20 inside full pipeline: EPF 24 == EPF 20 (0.2x)
    //    5.25 * 0.6 * 0.20 = 0.63
    let full_epf24 = combat::resolve_damage_with_epf(10.0, true, 20.0, 8.0, 24, 2);
    assert(approx_f64(full_epf24, 0.63));

    // 4. Resistance V yields total immunity regardless of crit/armor/EPF
    assert(approx_f64(combat::resolve_damage_with_epf(20.0, true, 0.0, 0.0, 0, 5), 0.0));

    // 5. swing_final_damage applies crit -> armor (player only) -> resistance
    let sw = combat::AttackSwing { base_damage: 10.0, is_critical: true };
    assert(approx_f64(combat::swing_final_damage(sw, 20.0, 8.0, 1, true), 4.2));
    assert(approx_f64(combat::swing_final_damage(sw, 20.0, 8.0, 1, false), 12.0));
}

fn test_projectile_kinds_count_and_helpers() {
    assert(combat_sim::PROJ_ENDER_PEARL == 7);
    assert(combat_sim::PROJ_WIND_CHARGE == 8);
    assert(combat_sim::PROJ_KIND_COUNT == 9);
    assert(combat_sim::resolved_projectile_kind_name(combat_sim::PROJ_ENDER_PEARL) == "ender_pearl");
    assert(combat_sim::resolved_projectile_kind_name(combat_sim::PROJ_WIND_CHARGE) == "wind_charge");
    assert(combat_sim::resolved_projectile_kind_from_name("ender_pearl") == combat_sim::PROJ_ENDER_PEARL);
    assert(combat_sim::resolved_projectile_kind_from_name("wind_charge") == combat_sim::PROJ_WIND_CHARGE);
    assert(combat_sim::resolved_projectile_kind_from_name("breeze_wind_charge") == combat_sim::PROJ_WIND_CHARGE);
    assert(approx_f64(combat_sim::resolved_gravity_for_kind(combat_sim::PROJ_ENDER_PEARL), 0.03));
    assert(approx_f64(combat_sim::resolved_drag_for_kind(combat_sim::PROJ_ENDER_PEARL), 0.99));
    assert(approx_f64(combat_sim::resolved_water_drag_for_kind(combat_sim::PROJ_ENDER_PEARL), 0.80));
    assert(approx_f64(combat_sim::resolved_default_speed_for_kind(combat_sim::PROJ_ENDER_PEARL, 0.0), 1.5));
    assert(approx_f64(combat_sim::resolved_default_damage_for_kind(combat_sim::PROJ_ENDER_PEARL), 0.0));
    assert(approx_f64(combat_sim::ENDER_PEARL_TELEPORT_DAMAGE, 5.0));
    assert(approx_f64(combat_sim::resolved_gravity_for_kind(combat_sim::PROJ_WIND_CHARGE), 0.0));
    assert(approx_f64(combat_sim::resolved_drag_for_kind(combat_sim::PROJ_WIND_CHARGE), 1.0));
    assert(approx_f64(combat_sim::resolved_water_drag_for_kind(combat_sim::PROJ_WIND_CHARGE), 1.0));
    assert(approx_f64(combat_sim::resolved_default_speed_for_kind(combat_sim::PROJ_WIND_CHARGE, 0.0), 1.5));
    assert(approx_f64(combat_sim::resolved_default_damage_for_kind(combat_sim::PROJ_WIND_CHARGE), 1.0));
    assert(approx_f64(combat_sim::WIND_CHARGE_BURST_RADIUS, 1.2));
    assert(approx_f64(combat_sim::WIND_CHARGE_KB_SCALE, 1.22));
}

fn test_ender_pearl_trajectory_and_impacts() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 909);
    var pmgr = player::Manager {};
    var mstore = mob::Store {};

    // 1. Air trajectory: initial throw speed 1.5, drag 0.99 applied before gravity 0.03
    var air_ps = combat_sim::ProjectileStore {};
    let pid = combat_sim::spawn_ender_pearl(air_ps, 101, 0.0, 20.0, 0.0, 0.0, 0.0);
    assert(pid >= combat_sim::PROJ_EID_MIN);
    assert(air_ps.items[0].kind == combat_sim::PROJ_ENDER_PEARL);
    assert(approx_f64(air_ps.items[0].vx, 0.0));
    assert(approx_f64(air_ps.items[0].vy, 0.0));
    assert(approx_f64(air_ps.items[0].vz, 1.5));
    let _ = combat_sim::tick_projectiles_full(air_ps, w, pmgr, mstore);
    assert(approx_f64(air_ps.items[0].z, 1.5));
    assert(approx_f64(air_ps.items[0].vz, 1.5 * 0.99));
    assert(approx_f64(air_ps.items[0].vy, -0.03));
    let _ = combat_sim::tick_projectiles_full(air_ps, w, pmgr, mstore);
    assert(approx_f64(air_ps.items[0].vz, 1.5 * 0.99 * 0.99));
    assert(approx_f64(air_ps.items[0].vy, -0.03 * 0.99 - 0.03));

    // 2. Water drag: 0.80 inertia + 0.03 gravity
    var wx: i32 = 10;
    while wx < 15 {
        world::set_block(w, wx, 20, 0, blocks::WATER);
        wx++;
    }
    var wat_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        wat_ps, 101, false, combat_sim::PROJ_ENDER_PEARL,
        10.5, 20.5, 0.5, 1.0, 0.0, 0.0, 0.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::tick_projectiles_full(wat_ps, w, pmgr, mstore);
    assert(approx_f64(wat_ps.items[0].vx, 0.80));
    assert(approx_f64(wat_ps.items[0].vy, -0.03));

    // 3. Block impact: removes projectile, records safe pre-solid teleport coords & 5.0 self-damage
    world::set_block(w, 20, 10, 0, blocks::STONE);
    var blk_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        blk_ps, 101, false, combat_sim::PROJ_ENDER_PEARL,
        20.5, 11.5, 0.5, 0.0, -1.0, 0.0, 0.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::tick_projectiles_full(blk_ps, w, pmgr, mstore);
    assert(!blk_ps.items[0].alive);
    assert(blk_ps.hits.len == 1);
    let bhit = blk_ps.hits[0];
    assert(bhit.proj_kind == combat_sim::PROJ_ENDER_PEARL);
    assert(bhit.shooter_id == 101);
    assert(bhit.target_kind == combat_sim::HitTargetKind.Block);
    assert(approx_f64(bhit.damage, 0.0));
    assert(bhit.teleport_shooter);
    assert(approx_f64(bhit.teleport_x, 20.5));
    assert(approx_f64(bhit.teleport_y, 11.0));
    assert(approx_f64(bhit.teleport_z, 0.5));
    assert(approx_f64(bhit.shooter_self_damage, 5.0));
    assert(!bhit.wind_burst);

    // 4. Player entity impact: 0.0 damage + hurt/knockback trigger + teleport metadata
    let victim_idx = player::spawn_player(pmgr, "PearlVictim", version::Edition.Java, 30.0, 4.0, 0.0, 0);
    var pl_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        pl_ps, 999, false, combat_sim::PROJ_ENDER_PEARL,
        28.5, 4.9, 0.0, 1.5, 0.0, 0.0, 4.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let phits = combat_sim::tick_projectiles_full(pl_ps, w, pmgr, mstore);
    assert(phits == 1);
    assert(!pl_ps.items[0].alive);
    assert(pmgr.players[victim_idx].health == 20.0);
    assert(pmgr.players[victim_idx].pending_hurt);
    assert(pmgr.players[victim_idx].pending_kb);
    assert(pmgr.players[victim_idx].push_vx > 0.0);
    assert(pl_ps.hits.len == 1);
    assert(pl_ps.hits[0].target_kind == combat_sim::HitTargetKind.Player);
    assert(approx_f64(pl_ps.hits[0].damage, 0.0));
    assert(pl_ps.hits[0].teleport_shooter);
    assert(approx_f64(pl_ps.hits[0].shooter_self_damage, 5.0));

    // 5. Mob entity impact: 0.0 damage + hurt/knockback trigger + teleport metadata
    let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE, 40.0, 4.0, 0.0);
    var mb_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        mb_ps, 999, false, combat_sim::PROJ_ENDER_PEARL,
        38.5, 4.5, 0.0, 1.5, 0.0, 0.0, 4.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let mhits = combat_sim::tick_projectiles_full(mb_ps, w, pmgr, mstore);
    assert(mhits == 1);
    assert(!mb_ps.items[0].alive);
    assert(mstore.mobs[0].health == 20.0);
    assert(mstore.mobs[0].hurt_ticks == 10);
    assert(mstore.mobs[0].kb_vx > 0.0);
    assert(mb_ps.hits.len == 1);
    assert(mb_ps.hits[0].target_kind == combat_sim::HitTargetKind.Mob);
    assert(approx_f64(mb_ps.hits[0].damage, 0.0));
    assert(mb_ps.hits[0].teleport_shooter);
    assert(approx_f64(mb_ps.hits[0].shooter_self_damage, 5.0));
}

fn test_wind_charge_trajectory_and_burst() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 910);
    var pmgr = player::Manager {};
    var mstore = mob::Store {};

    // 1. Player (1.5) & Breeze mob (0.7) launch speeds + zero-gravity straight flight (air drag 1.0)
    var air_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_wind_charge(air_ps, 201, 0.0, 25.0, 0.0, 0.0, 0.0);
    let _ = combat_sim::spawn_wind_charge_dim(air_ps, 202, true, 0.0, 25.0, -5.0, 0.0, 0.0, 0);
    assert(air_ps.items[0].kind == combat_sim::PROJ_WIND_CHARGE);
    assert(approx_f64(air_ps.items[0].vz, 1.5));
    assert(approx_f64(air_ps.items[0].damage, 1.0));
    assert(approx_f64(air_ps.items[1].vz, 0.7));
    for _ in 5 {
        let _ = combat_sim::tick_projectiles_full(air_ps, w, pmgr, mstore);
    }
    assert(air_ps.items[0].alive);
    assert(approx_f64(air_ps.items[0].y, 25.0));
    assert(approx_f64(air_ps.items[0].z, 7.5));
    assert(approx_f64(air_ps.items[0].vy, 0.0));
    assert(approx_f64(air_ps.items[0].vz, 1.5));

    // 2. Water drag 1.0 & max-age cap expiration
    var wx: i32 = 10;
    while wx < 15 {
        world::set_block(w, wx, 25, 1, blocks::WATER);
        wx++;
    }
    var wat_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        wat_ps, 201, false, combat_sim::PROJ_WIND_CHARGE,
        10.5, 25.5, 1.5, 1.5, 0.0, 0.0, 1.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::tick_projectiles_full(wat_ps, w, pmgr, mstore);
    assert(approx_f64(wat_ps.items[0].vx, 1.5));
    assert(approx_f64(wat_ps.items[0].vy, 0.0));
    wat_ps.items[0].age_ticks = combat_sim::PROJ_MAX_AGE;
    let _ = combat_sim::tick_projectiles_full(wat_ps, w, pmgr, mstore);
    assert(!wat_ps.items[0].alive);

    // 3. Block impact: non-destructive, non-lethal radial burst (radius 1.2) launches shooter upward
    world::set_block(w, 50, 3, 0, blocks::STONE);
    let jumper = player::spawn_player(pmgr, "WindJumper", version::Edition.Java, 50.5, 4.0, 0.5, 0);
    let far_p = player::spawn_player(pmgr, "FarPlayer", version::Edition.Java, 53.0, 4.0, 0.5, 0);
    var blk_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        blk_ps, pmgr.players[jumper].entity_id, false, combat_sim::PROJ_WIND_CHARGE,
        50.5, 4.3, 0.5, 0.0, -1.5, 0.0, 1.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let _ = combat_sim::tick_projectiles_full(blk_ps, w, pmgr, mstore);
    assert(!blk_ps.items[0].alive);
    assert(world::get_block(w, 50, 3, 0) == blocks::STONE);
    assert(pmgr.players[jumper].health == 20.0);
    assert(pmgr.players[jumper].push_vy > 0.0);
    assert(pmgr.players[jumper].pending_kb && pmgr.players[jumper].pending_kb_y > 0.0);
    assert(approx_f64(pmgr.players[far_p].push_vx, 0.0) && !pmgr.players[far_p].pending_kb);
    assert(blk_ps.hits.len == 1);
    let whit = blk_ps.hits[0];
    assert(whit.proj_kind == combat_sim::PROJ_WIND_CHARGE);
    assert(whit.target_kind == combat_sim::HitTargetKind.Block);
    assert(!whit.teleport_shooter);
    assert(whit.wind_burst);
    assert(approx_f64(whit.burst_radius, 1.2));
    assert(whit.burst_affected_count == 1);

    // 4. Direct mob impact: 1.0 direct damage + non-lethal burst pushes nearby mob (ignores far mob)
    let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE, 60.0, 4.0, 0.0);
    let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE, 60.5, 4.0, 0.0);
    let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE, 63.0, 4.0, 0.0);
    var mb_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        mb_ps, 201, false, combat_sim::PROJ_WIND_CHARGE,
        58.6, 4.5, 0.0, 1.5, 0.0, 0.0, 1.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let mhits = combat_sim::tick_projectiles_full(mb_ps, w, pmgr, mstore);
    assert(mhits == 1);
    assert(!mb_ps.items[0].alive);
    assert(mstore.mobs[0].health == 19.0);
    assert(mstore.mobs[1].health == 20.0);
    assert(mstore.mobs[1].kb_vx > 0.0);
    assert(mstore.mobs[2].health == 20.0);
    assert(approx_f64(mstore.mobs[2].kb_vx, 0.0));
    assert(mb_ps.hits.len == 1);
    assert(mb_ps.hits[0].target_kind == combat_sim::HitTargetKind.Mob);
    assert(approx_f64(mb_ps.hits[0].damage, 1.0));
    assert(mb_ps.hits[0].wind_burst);
    assert(approx_f64(mb_ps.hits[0].burst_radius, 1.2));
    assert(mb_ps.hits[0].burst_affected_count == 2);

    // 5. Direct player impact: 1.0 direct damage + wind burst metadata
    let p_target = player::spawn_player(pmgr, "WindTarget", version::Edition.Java, 70.0, 4.0, 0.0, 0);
    var pl_ps = combat_sim::ProjectileStore {};
    let _ = combat_sim::spawn_projectile_kind(
        pl_ps, 201, false, combat_sim::PROJ_WIND_CHARGE,
        68.6, 4.9, 0.0, 1.5, 0.0, 0.0, 1.0, 0.0, player::EFFECT_NONE, 0, 0,
    );
    let phits = combat_sim::tick_projectiles_full(pl_ps, w, pmgr, mstore);
    assert(phits == 1);
    assert(!pl_ps.items[0].alive);
    assert(pmgr.players[p_target].health == 19.0);
    assert(pmgr.players[p_target].pending_hurt);
    assert(pmgr.players[p_target].push_vx > 0.0);
    assert(pl_ps.hits.len == 1);
    assert(pl_ps.hits[0].target_kind == combat_sim::HitTargetKind.Player);
    assert(approx_f64(pl_ps.hits[0].damage, 1.0));
    assert(pl_ps.hits[0].wind_burst);
    assert(approx_f64(pl_ps.hits[0].burst_radius, 1.2));
    assert(pl_ps.hits[0].burst_affected_count == 1);
}

fn test_projectiles_spawn_tables_and_breeze_drain() {
    // Base tables in projectiles_spawn.goose now cover all 9 canonical kinds directly (ICR-W14-05-01).
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_ENDER_PEARL) == "ender_pearl");
    assert(combat_sim::projectile_kind_name(combat_sim::PROJ_WIND_CHARGE) == "wind_charge");
    assert(combat_sim::projectile_kind_from_name("ender_pearl") == combat_sim::PROJ_ENDER_PEARL);
    assert(combat_sim::projectile_kind_from_name("wind_charge") == combat_sim::PROJ_WIND_CHARGE);
    assert(combat_sim::projectile_kind_from_name("breeze_wind_charge") == combat_sim::PROJ_WIND_CHARGE);
    assert(approx_f64(combat_sim::gravity_for_kind(combat_sim::PROJ_ENDER_PEARL), 0.03));
    assert(approx_f64(combat_sim::gravity_for_kind(combat_sim::PROJ_WIND_CHARGE), 0.0));
    assert(approx_f64(combat_sim::drag_for_kind(combat_sim::PROJ_ENDER_PEARL), 0.99));
    assert(approx_f64(combat_sim::drag_for_kind(combat_sim::PROJ_WIND_CHARGE), 1.0));
    assert(approx_f64(combat_sim::water_drag_for_kind(combat_sim::PROJ_ENDER_PEARL), 0.80));
    assert(approx_f64(combat_sim::water_drag_for_kind(combat_sim::PROJ_WIND_CHARGE), 1.0));
    assert(approx_f64(combat_sim::default_speed_for_kind(combat_sim::PROJ_ENDER_PEARL, 0.0), 1.5));
    assert(approx_f64(combat_sim::default_speed_for_kind(combat_sim::PROJ_WIND_CHARGE, 0.0), 1.5));
    assert(approx_f64(combat_sim::default_damage_for_kind(combat_sim::PROJ_ENDER_PEARL), 0.0));
    assert(approx_f64(combat_sim::default_damage_for_kind(combat_sim::PROJ_WIND_CHARGE), 1.0));
    assert(combat_sim::RANGED_WIND_CHARGE == 8);

    // spawn_projectile_aimed_dim applies player speed (1.5) vs Breeze mob speed (0.7) & preserves dim.
    var ps = combat_sim::ProjectileStore {};
    let ep_id = combat_sim::spawn_ender_pearl_dim(ps, 301, 1.0, 10.0, 2.0, 0.0, 0.0, world::DIM_END);
    assert(ep_id >= combat_sim::PROJ_EID_MIN);
    assert(ps.items[0].kind == combat_sim::PROJ_ENDER_PEARL);
    assert(ps.items[0].dim == world::DIM_END);
    assert(approx_f64(ps.items[0].vz, 1.5));

    let pwc_id = combat_sim::spawn_projectile_aimed_dim(
        ps, 302, false, combat_sim::PROJ_WIND_CHARGE,
        0.0, 10.0, 0.0, 0.0, 0.0,
        combat_sim::WIND_CHARGE_DIRECT_DAMAGE, 0.0, player::EFFECT_NONE, 0, 0, world::DIM_NETHER,
    );
    assert(pwc_id >= combat_sim::PROJ_EID_MIN);
    assert(ps.items[1].dim == world::DIM_NETHER);
    assert(approx_f64(ps.items[1].vz, 1.5));

    let mwc_id = combat_sim::spawn_projectile_aimed_dim(
        ps, 303, true, combat_sim::PROJ_WIND_CHARGE,
        0.0, 10.0, 0.0, 0.0, 0.0,
        combat_sim::WIND_CHARGE_DIRECT_DAMAGE, 0.0, player::EFFECT_NONE, 0, 0, world::DIM_OVERWORLD,
    );
    assert(mwc_id >= combat_sim::PROJ_EID_MIN);
    assert(approx_f64(ps.items[2].vz, 0.7));

    // drain_mob_projectiles maps RANGED_WIND_CHARGE -> PROJ_WIND_CHARGE at Breeze speed 0.7.
    var mstore = mob::Store {};
    mstore.pending_projectiles.push(mob::QueuedProjectile {
        shooter_id:   10042,
        target_id:    101,
        ranged_kind:  combat_sim::RANGED_WIND_CHARGE,
        x:            4.0,
        y:            8.0,
        z:            4.0,
        yaw:          0.0,
        pitch:        0.0,
        damage:       combat_sim::WIND_CHARGE_DIRECT_DAMAGE,
        blast_power:  0.0,
        effect_id:    player::EFFECT_NONE,
        effect_amp:   0,
        effect_ticks: 0,
        dim:          world::DIM_NETHER,
    });
    var drain_ps = combat_sim::ProjectileStore {};
    let spawned = combat_sim::drain_mob_projectiles(mstore, drain_ps);
    assert(spawned == 1);
    assert(mstore.pending_projectiles.len == 0);
    assert(drain_ps.items.len == 1);
    assert(drain_ps.items[0].kind == combat_sim::PROJ_WIND_CHARGE);
    assert(drain_ps.items[0].shooter_is_mob);
    assert(drain_ps.items[0].dim == world::DIM_NETHER);
    assert(approx_f64(drain_ps.items[0].vz, 0.7));
    assert(approx_f64(drain_ps.items[0].damage, 1.0));
}

fn test_throwable_item_cooldowns() {
    assert(combat_sim::ENDER_PEARL_COOLDOWN_TICKS == 20);
    assert(combat_sim::WIND_CHARGE_COOLDOWN_TICKS == 10);
    assert(combat_sim::item_cooldown_ticks_for_kind(combat_sim::PROJ_ENDER_PEARL) == 20);
    assert(combat_sim::item_cooldown_ticks_for_kind(combat_sim::PROJ_WIND_CHARGE) == 10);
    assert(combat_sim::item_cooldown_ticks_for_kind(combat_sim::PROJ_ARROW) == 0);

    var cs = combat_sim::ProjectileCooldownStore {};
    assert(!combat_sim::is_projectile_on_cooldown(cs, 101, combat_sim::PROJ_ENDER_PEARL, 0));
    assert(combat_sim::projectile_cooldown_remaining(cs, 101, combat_sim::PROJ_ENDER_PEARL, 0) == 0);

    // Ender pearl: 20-tick cooldown per player & projectile kind.
    combat_sim::start_projectile_cooldown(cs, 101, combat_sim::PROJ_ENDER_PEARL, 10, combat_sim::ENDER_PEARL_COOLDOWN_TICKS);
    assert(combat_sim::is_projectile_on_cooldown(cs, 101, combat_sim::PROJ_ENDER_PEARL, 10));
    assert(combat_sim::projectile_cooldown_remaining(cs, 101, combat_sim::PROJ_ENDER_PEARL, 10) == 20);
    assert(combat_sim::projectile_cooldown_remaining(cs, 101, combat_sim::PROJ_ENDER_PEARL, 29) == 1);
    assert(!combat_sim::is_projectile_on_cooldown(cs, 101, combat_sim::PROJ_ENDER_PEARL, 30));

    // Independent across projectile kinds and player entity IDs.
    assert(!combat_sim::is_projectile_on_cooldown(cs, 101, combat_sim::PROJ_WIND_CHARGE, 15));
    assert(!combat_sim::is_projectile_on_cooldown(cs, 102, combat_sim::PROJ_ENDER_PEARL, 15));

    // Wind charge: 10-tick cooldown.
    combat_sim::start_projectile_cooldown(cs, 101, combat_sim::PROJ_WIND_CHARGE, 15, combat_sim::WIND_CHARGE_COOLDOWN_TICKS);
    assert(combat_sim::projectile_cooldown_remaining(cs, 101, combat_sim::PROJ_WIND_CHARGE, 15) == 10);
    assert(combat_sim::projectile_cooldown_remaining(cs, 101, combat_sim::PROJ_WIND_CHARGE, 24) == 1);
    assert(!combat_sim::is_projectile_on_cooldown(cs, 101, combat_sim::PROJ_WIND_CHARGE, 25));

    // Recycling expired slot keeps store compact.
    assert(cs.entries.len == 2);
    combat_sim::start_projectile_cooldown(cs, 103, combat_sim::PROJ_ENDER_PEARL, 50, combat_sim::ENDER_PEARL_COOLDOWN_TICKS);
    assert(cs.entries.len == 2);
    assert(combat_sim::is_projectile_on_cooldown(cs, 103, combat_sim::PROJ_ENDER_PEARL, 60));

    combat_sim::clear_projectile_cooldowns(cs);
    assert(cs.entries.len == 0);
}

fn test_pearl_endermite_roll_and_eye_height_parity() {
    // 5% Endermite roll distribution over 1000 deterministic samples (expected ~50).
    var r = rng { 26305 };
    var hits: i32 = 0;
    for _ in 1000 {
        if combat_sim::ender_pearl_spawns_endermite(r) { hits++; }
    }
    assert(hits > 15 && hits < 95);

    // Endermite resolves cleanly via vanilla entity ID 43 (MOB_VANILLA_GENERIC).
    var mstore = mob::Store {};
    let em_id = mob::spawn_by_name_dim(mstore, "endermite", 12.0, 4.0, 12.0, world::DIM_END);
    assert(em_id >= 0);
    assert(mstore.mobs.len == 1);
    assert(mstore.mobs[0].vanilla_entity_id == 43);
    assert(mstore.mobs[0].species == mob::MOB_VANILLA_GENERIC);
    assert(mstore.mobs[0].dim == world::DIM_END);
    assert(mstore.mobs[0].is_living);
    assert(mstore.mobs[0].max_health == 8.0);

    // Unified pose eye heights (ICR-PL02-02C).
    assert(approx_f64(anticheat::player_eye_height(false, false, false, false), 1.62));
    assert(approx_f64(anticheat::player_eye_height(true, false, false, false), 1.27));
    assert(approx_f64(anticheat::player_eye_height(false, true, false, false), 0.4));
    assert(approx_f64(anticheat::player_eye_height(false, false, true, false), 0.4));
    assert(approx_f64(anticheat::player_eye_height(false, false, false, true), 0.2));
}

fn main() {
    test_critical_hit_multiplier();
    test_armor_and_toughness_formula();
    test_resistance_formula();
    test_protection_epf_formula();
    test_full_java263_damage_pipeline();
    test_projectile_kinds_count_and_helpers();
    test_ender_pearl_trajectory_and_impacts();
    test_wind_charge_trajectory_and_burst();
    test_projectiles_spawn_tables_and_breeze_drain();
    test_throwable_item_cooldowns();
    test_pearl_endermite_roll_and_eye_height_parity();
    print("[PASS] test_area09_combat");
}
