// Deterministic unit tests for Java 26.3 damage-type hunger exhaustion parity
// in src/entity/player/vitals_combat.goose (ICR-W9-VITALS-01-02 / W13-P06).

import std;
import math;
import lw from "../src";
import lw.core.version;
import lw.gameplay.item;
import lw.entity.player;

fn approx_f32(a: f32, b: f32) -> bool {
    return abs(a - b) < 0.0001;
}

fn test_damage_cause_exhaustion_table() {
    // Non-bypassing Java 26.3 damage types -> 0.1F exhaustion
    let non_bypassing: const u8[:][16] = [
        "",
        "player_attack",
        "mob_attack",
        "arrow",
        "in_fire",
        "lava",
        "cactus",
        "hotFloor",
        "hot_floor",
        "falling_anvil",
        "explosion",
        "lightning_bolt",
        "campfire",
        "sweet_berry_bush",
        "minecraft:lava",
        "minecraft:cactus",
    ];
    for c in non_bypassing {
        assert(approx_f32(player::damage_cause_exhaustion(c, false), 0.1));
        assert(approx_f32(player::damage_cause_exhaustion(c, true), 0.0));
    }

    // Bypassing / zero-exhaustion Java 26.3 damage types -> 0.0F exhaustion
    let zero_exh: const u8[:][24] = [
        "starve",
        "void",
        "out_of_world",
        "generic_kill",
        "generic",
        "fall",
        "drown",
        "wither",
        "on_fire",
        "fire",
        "inWall",
        "in_wall",
        "freeze",
        "cramming",
        "dragon_breath",
        "fly_into_wall",
        "ender_pearl",
        "stalagmite",
        "magic",
        "indirect_magic",
        "sonic_boom",
        "outside_border",
        "minecraft:starve",
        "minecraft:out_of_world",
    ];
    for c in zero_exh {
        assert(approx_f32(player::damage_cause_exhaustion(c, false), 0.0));
        assert(approx_f32(player::damage_cause_exhaustion(c, true), 0.0));
    }
}

fn test_apply_damage_exhaustion_survival_and_adventure() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "ExhBot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];
    p.hunger_state.exhaustion = 0.0;

    // 1. Non-bypassing damage adds 0.1 exhaustion
    let d1 = player::apply_damage(p, 2.0, false, false);
    assert(d1 > 0.0 && approx_f32(p.hunger_state.exhaustion, 0.1));

    // 2. Hit during invulnerability window deals 0 damage and adds 0 exhaustion
    assert(p.invuln_ticks > 0);
    let d_inv = player::apply_damage(p, 2.0, false, false);
    assert(d_inv == 0.0 && approx_f32(p.hunger_state.exhaustion, 0.1));

    // 3. Non-bypassing in_fire adds +0.1 exhaustion
    p.invuln_ticks = 0;
    let d_fire = player::apply_damage_with_epf_cause(p, 1.0, false, false, 0, "in_fire");
    assert(d_fire > 0.0 && approx_f32(p.hunger_state.exhaustion, 0.2));

    // 4. Bypassing damage (bypass_armor = true) adds 0.0 exhaustion
    p.invuln_ticks = 0;
    let d_byp = player::apply_damage(p, 2.0, false, true);
    assert(d_byp > 0.0 && approx_f32(p.hunger_state.exhaustion, 0.2));

    // 5. Explicit zero-exhaustion causes add 0.0 exhaustion even if bypass_armor = false
    let zero_causes: const u8[:][5] = ["starve", "fall", "on_fire", "inWall", "freeze"];
    for c in zero_causes {
        p.invuln_ticks = 0;
        p.health = 20.0;
        let dz = player::apply_damage_with_epf_cause(p, 1.0, false, false, 0, c);
        assert(dz > 0.0 && approx_f32(p.hunger_state.exhaustion, 0.2));
    }

    // 6. Zero/negative raw damage and 100% resistance (dmg == 0) add 0.0 exhaustion
    p.invuln_ticks = 0;
    assert(player::apply_damage(p, 0.0, false, false) == 0.0);
    assert(approx_f32(p.hunger_state.exhaustion, 0.2));
    assert(player::apply_effect(p, player::EFFECT_RESISTANCE, 4, 200));
    assert(player::apply_damage(p, 4.0, false, false) == 0.0);
    assert(approx_f32(p.hunger_state.exhaustion, 0.2));
    player::clear_effects(p);

    // 7. Adventure mode (gamemode 2) also adds 0.1 on non-bypassing damage
    assert(player::set_player_gamemode(p, 2));
    p.invuln_ticks = 0;
    p.health = 20.0;
    let d_adv = player::apply_damage(p, 2.0, false, false);
    assert(d_adv > 0.0 && approx_f32(p.hunger_state.exhaustion, 0.3));

    // 8. Creative (1) and Spectator (3) take 0 damage and add 0.0 exhaustion
    assert(player::set_player_gamemode(p, 1));
    p.invuln_ticks = 0;
    assert(player::apply_damage(p, 4.0, false, false) == 0.0);
    assert(approx_f32(p.hunger_state.exhaustion, 0.3));

    assert(player::set_player_gamemode(p, 3));
    p.invuln_ticks = 0;
    assert(player::apply_damage(p, 4.0, false, false) == 0.0);
    assert(approx_f32(p.hunger_state.exhaustion, 0.3));
}

fn test_melee_shield_block_and_unblocked_exhaustion() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "ShieldBot", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    let p .= pmgr.players[idx];
    p.hunger_state.exhaustion = 0.0;
    let shield_id = item::id_by_name("minecraft:shield");
    assert(shield_id != 0);
    p.inventory[player::SLOT_OFFHAND] = item::ItemStack { item_id: shield_id, count: 1 };
    p.sneaking = true;

    // Shield-blocked melee hit: 0 damage, 0 exhaustion
    let d_blk, was_blk = player::apply_melee_damage(p, 6.0, false, item::ITEM_IRON_SWORD);
    assert(was_blk && d_blk == 0.0 && approx_f32(p.hunger_state.exhaustion, 0.0));

    // Axe disables shield; Vanilla still blocks the disabling hit itself -> 0 damage, 0 exhaustion (BH-R1-161)
    let d_axe, axe_blk = player::apply_melee_damage(p, 6.0, false, item::ITEM_DIAMOND_AXE);
    assert(axe_blk && d_axe == 0.0 && approx_f32(p.hunger_state.exhaustion, 0.0));

    // Subsequent sword hit while shield disabled deals damage -> +0.1 exhaustion
    p.invuln_ticks = 0;
    let d_sw, sw_blk = player::apply_melee_damage(p, 4.0, false, item::ITEM_IRON_SWORD);
    assert(!sw_blk && d_sw > 0.0 && approx_f32(p.hunger_state.exhaustion, 0.1));
}

fn test_env_damage_and_fall_exhaustion() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "EnvBot", version::Edition.Java, 0.5, 70.0, 0.5, 0);
    let p .= pmgr.players[idx];
    p.hunger_state.exhaustion = 0.0;

    // Non-bypassing env causes add +0.1 each
    let _ = player::apply_env_damage(p, 1.0, "cactus", false);
    assert(approx_f32(p.hunger_state.exhaustion, 0.1));
    let _ = player::apply_env_damage(p, 1.0, "lava", false);
    assert(approx_f32(p.hunger_state.exhaustion, 0.2));
    let _ = player::apply_env_damage(p, 1.0, "hotFloor", false);
    assert(approx_f32(p.hunger_state.exhaustion, 0.3));
    let _ = player::apply_env_damage(p, 1.0, "falling_anvil", false);
    assert(approx_f32(p.hunger_state.exhaustion, 0.4));

    // Bypassing / zero-exhaustion env causes add +0.0
    let zero_env: const u8[:][8] = ["void", "out_of_world", "generic_kill", "drown", "wither", "starve", "fire", "on_fire"];
    for c in zero_env {
        p.health = 20.0;
        let _ = player::apply_env_damage(p, 1.0, c, false);
        assert(approx_f32(p.hunger_state.exhaustion, 0.4));
    }

    // Fall damage via movement landing adds 0.0 exhaustion
    p.health = 20.0;
    p.invuln_ticks = 0;
    p.y = 70.0;
    p.on_ground = false;
    let _ = player::update_movement_at_ns(p, 0.5, 64.0, 0.5, false, 1000000);
    let f_dmg = player::update_movement_at_ns(p, 0.5, 64.0, 0.5, true, 2000000);
    assert(f_dmg > 0.0 && approx_f32(p.hunger_state.exhaustion, 0.4));

    // Creative mode with allow_creative = true adds 0.0 exhaustion even for non-bypassing cause
    assert(player::set_player_gamemode(p, 1));
    p.health = 20.0;
    let _ = player::apply_env_damage(p, 4.0, "void", true);
    assert(approx_f32(p.health, 16.0) && approx_f32(p.hunger_state.exhaustion, 0.4));
    let _ = player::apply_env_damage(p, 2.0, "lava", true);
    assert(approx_f32(p.health, 14.0) && approx_f32(p.hunger_state.exhaustion, 0.4));
}

fn run_all() {
    test_damage_cause_exhaustion_table();
    test_apply_damage_exhaustion_survival_and_adventure();
    test_melee_shield_block_and_unblocked_exhaustion();
    test_env_damage_and_fall_exhaustion();
    print("[PASS] test_vitals_combat");
}

fn main() {
    run_all();
}
