// Area 08 deterministic tests: Mob registry tags & attributes, daylight burning
// (helmet/water/shade protection), passive panic & breeding (600t love, 24000t baby,
// 6000t cooldown), neutral anger & pack retaliation (wolf, enderman, zombified piglin,
// iron golem), hostile AI (creeper 30t fuse & >7b cancel, skeleton bow strafe, spider leap,
// enderman teleport on water/projectile), mob caps (70/10/15/5) & 24-128 spawn/despawn
// sphere & biome-aware spawning (incl. dappled_forest index 8), and 3D A* pathfinding
// (headroom jump-up, wall-safe drop-down, doors, fluid avoidance, scratch reuse).

import std;
import math;
import binary;
import lw from "../src";
import lw.core.version;
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.loot;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.world;
import lw.world.weather;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.mobspawn;
import lw.entity.pathfind;
import lw.entity.spatial;
import lw.entity.boat;
import lw.entity.vehicle.minecart;
import lw.protocol.codec;
import lw.protocol.java_packets;

fn run_all() {
    test_mob_registry_tags_and_attributes();
    test_daylight_burning_helmet_water_and_shade();
    test_passive_panic_tempt_and_breeding();
    test_neutral_anger_and_pack_retaliation();
    test_hostile_ai_creeper_skeleton_spider_enderman();
    test_mob_caps_spawn_sphere_despawn_and_biomes();
    test_astar_3d_doors_fluids_and_spatial_scratch();
    test_mob_fall_damage_and_high_drop_zombie();
    test_water_physics_iron_golem_water_damage_and_vanilla_ai();
    test_ai_goal_priority_and_mutex_flags();
    test_brain_sensors_and_memory_expiration();
    test_wired_piglin_wolf_boat_parity();
    test_astar_3d_node_costs_doors_fences_climbs_and_malus();
    test_mb1_air_drag_lava_physics_step_height_and_pumpkin_gaze();
    test_mb2_danger_malus_unlit_campfire_step_down_and_zero_alloc_scratch();
    test_mb3_hostile_overworld_a();
    test_mb4_hostile_overworld_b();
    test_mb5_mb6_passive_shearing_milking_taming();
    test_mb11_caps_despawn_slime_chunks_and_spawners();
    test_mb12_mb13_loot_predicates_boats_and_mounts();
    test_wired_hostile_b_witch_and_enderman_parity();
    test_java26_species_mob_metadata();
    test_java26_mob_equipment_and_attributes();
    test_vp_w9_mb08_spawn_categories_and_despawn();
    test_bh_r1_051_to_054_mob_despawn_rain_and_sunburn();
    print("[PASS] test_area08_mobs");
}

fn main() {
    run_all();
}

fn test_mob_registry_tags_and_attributes() {
    assert(mob::MOB_SPECIES_COUNT == 30);
    for id in mob::MOB_SPECIES_COUNT {
        let def = mob::def_by_id(id as u8);
        assert(def.max_health > 0.0);
        assert(def.width > 0.0 && def.height > 0.0 && def.eye_height > 0.0);
        assert(def.move_speed > 0.0 && def.follow_range > 0.0);
    }

    // Undead tags
    let undead: u8[10] = [
        mob::MOB_ZOMBIE, mob::MOB_HUSK, mob::MOB_ZOMBIE_VILLAGER, mob::MOB_DROWNED,
        mob::MOB_SKELETON, mob::MOB_STRAY, mob::MOB_BOGGED, mob::MOB_WITHER_SKELETON,
        mob::MOB_PHANTOM, mob::MOB_ZOMBIFIED_PIGLIN,
    ];
    for sp in undead {
        assert(mob::is_undead(sp));
        assert(!mob::is_arthropod(sp));
    }

    // Arthropod tags
    assert(mob::is_arthropod(mob::MOB_SPIDER));
    assert(mob::is_arthropod(mob::MOB_CAVE_SPIDER));
    assert(mob::is_arthropod(mob::MOB_BEE));
    assert(!mob::is_undead(mob::MOB_SPIDER));

    // Aquatic tag
    assert(mob::is_aquatic(mob::MOB_DROWNED));
    assert(!mob::is_aquatic(mob::MOB_ZOMBIE));

    // Daylight burning flags
    assert(mob::def_by_id(mob::MOB_ZOMBIE).burns_in_daylight);
    assert(mob::def_by_id(mob::MOB_ZOMBIE_VILLAGER).burns_in_daylight);
    assert(mob::def_by_id(mob::MOB_DROWNED).burns_in_daylight);
    assert(mob::def_by_id(mob::MOB_SKELETON).burns_in_daylight);
    assert(mob::def_by_id(mob::MOB_STRAY).burns_in_daylight);
    assert(mob::def_by_id(mob::MOB_BOGGED).burns_in_daylight);
    assert(mob::def_by_id(mob::MOB_PHANTOM).burns_in_daylight);
    assert(!mob::def_by_id(mob::MOB_HUSK).burns_in_daylight);
    assert(!mob::def_by_id(mob::MOB_WITHER_SKELETON).burns_in_daylight);
    assert(!mob::def_by_id(mob::MOB_ZOMBIFIED_PIGLIN).burns_in_daylight);

    // Key vanilla 26.3 attributes
    let ghast = mob::def_by_id(mob::MOB_GHAST);
    assert(ghast.max_health == 10.0 && ghast.width == 4.0 && ghast.height == 4.0);
    let enderman = mob::def_by_id(mob::MOB_ENDERMAN);
    assert(enderman.max_health == 40.0 && enderman.attack_dmg == 7.0 && enderman.height == 2.9);
    let zpig = mob::def_by_name("minecraft:zombified_piglin");
    assert(zpig.species_id == mob::MOB_ZOMBIFIED_PIGLIN);
    assert(zpig.neutral && !zpig.hostile && zpig.fire_immune && zpig.is_undead);
    assert(mob::spawn_category(mob::MOB_ZOMBIFIED_PIGLIN) == mob::SPAWN_CAT_HOSTILE);
    assert(mob::spawn_category(mob::MOB_COW) == mob::SPAWN_CAT_CREATURE);
}

fn test_daylight_burning_helmet_water_and_shade() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 101);
    w.daytime = 1000; // bright daylight
    var pmgr = player::Manager {};
    var r = rng { 7 };

    // Water cell at (20, -60, 0) and shade roof at (30, -56, 0)
    world::set_block(w, 20, -60, 0, blocks::WATER);
    world::set_block(w, 30, -56, 0, blocks::STONE);

    var mstore = mob::Store {};
    let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE, 0.5, -60.0, 0.5);   // 0: exposed zombie -> burns
    let _ = mob::spawn_by_id(mstore, mob::MOB_SKELETON, 5.5, -60.0, 0.5); // 1: helmeted skeleton -> safe
    mstore.mobs[1].has_helmet = true;
    let _ = mob::spawn_by_id(mstore, mob::MOB_DROWNED, 10.5, -60.0, 0.5); // 2: exposed dry drowned -> burns
    let _ = mob::spawn_by_id(mstore, mob::MOB_PHANTOM, 15.5, -56.0, 0.5); // 3: exposed phantom -> burns
    let _ = mob::spawn_by_id(mstore, mob::MOB_DROWNED, 20.5, -60.0, 0.5); // 4: drowned in water -> safe
    let _ = mob::spawn_by_id(mstore, mob::MOB_SKELETON, 30.5, -60.0, 0.5); // 5: shaded skeleton -> safe
    let _ = mob::spawn_by_id(mstore, mob::MOB_HUSK, 35.5, -60.0, 0.5);    // 6: husk in sun -> safe

    for _ in 20 {
        // Keep mobs pinned to their test cells to avoid random wander leaving water/shade
        mstore.mobs[4].x = 20.5;
        mstore.mobs[4].z = 0.5;
        mstore.mobs[5].x = 30.5;
        mstore.mobs[5].z = 0.5;
        mob::tick_all(mstore, w, pmgr, r);
    }

    assert(mstore.mobs[0].health < 20.0 && mstore.mobs[0].fire_ticks > 0);
    assert(mstore.mobs[1].health == 20.0 && mstore.mobs[1].fire_ticks == 0);
    assert(mstore.mobs[2].health < 20.0 && mstore.mobs[2].fire_ticks > 0);
    assert(mstore.mobs[3].health < 20.0 && mstore.mobs[3].fire_ticks > 0);
    assert(mstore.mobs[4].health == 20.0 && mstore.mobs[4].fire_ticks == 0);
    assert(mstore.mobs[5].health == 20.0 && mstore.mobs[5].fire_ticks == 0);
    assert(mstore.mobs[6].health == 20.0 && mstore.mobs[6].fire_ticks == 0);
}

fn test_passive_panic_tempt_and_breeding() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 202);
    w.daytime = 6000;
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "Farmer", version::Edition.Java, 10.0, -60.0, 0.0, 0);
    var mstore = mob::Store {};
    var r = rng { 11 };

    // 1. Passive panic on hit
    let _ = mob::spawn_by_id(mstore, mob::MOB_COW, 12.0, -60.0, 0.0);
    let _, hit, _ = mob::damage_mob_by_attacker(mstore, 0, pmgr.players[pidx].entity_id, 2.0, 0.0, 0.0);
    assert(hit);
    assert(mstore.mobs[0].panic_ticks == mob::PANIC_DURATION_TICKS);
    assert(mstore.mobs[0].ai_state == mob::AIState.Flee);

    // 2. Food temptation (Cow follows player holding wheat)
    var tempt_store = mob::Store {};
    let _ = mob::spawn_by_id(tempt_store, mob::MOB_COW, 5.0, -60.0, 0.0);
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: item::ITEM_WHEAT, count: 4 };
    pmgr.players[pidx].selected_slot = 0;
    let x0 = tempt_store.mobs[0].x;
    for _ in 10 { mob::tick_all(tempt_store, w, pmgr, r); }
    assert(tempt_store.mobs[0].ai_state == mob::AIState.Follow);
    assert(tempt_store.mobs[0].x > x0);

    // 3. Breeding: love mode 600t, baby growth 24000t, cooldown 6000t
    var breed_store = mob::Store {};
    let _ = mob::spawn_by_id(breed_store, mob::MOB_COW, 0.0, -60.0, 0.0);
    let _ = mob::spawn_by_id(breed_store, mob::MOB_COW, 1.0, -60.0, 0.0);
    assert(!mob::feed_mob(breed_store, 0, "minecraft:carrot")); // wrong food for cow
    assert(mob::feed_mob(breed_store, 0, "minecraft:wheat"));
    assert(breed_store.mobs[0].love_ticks == mob::LOVE_DURATION_TICKS);
    assert(breed_store.mobs[0].love_ticks == 600);
    assert(!mob::feed_mob(breed_store, 0, "minecraft:wheat")); // already in love

    assert(mob::feed_mob(breed_store, 1, "minecraft:wheat"));
    assert(breed_store.mobs[1].love_ticks == 600);

    // Tick once: both adults are within 2 blocks -> spawn baby & apply 6000t cooldown
    // (mobs[1] ticks right after mobs[0] in the same tick, decrementing its cooldown to 5999)
    mob::tick_all(breed_store, w, pmgr, r);
    assert(mob::alive_count(breed_store) == 3);
    assert(breed_store.mobs[0].love_ticks == 0 && breed_store.mobs[0].breed_cooldown == mob::BREEDING_COOLDOWN_TICKS);
    assert(breed_store.mobs[1].love_ticks == 0 && breed_store.mobs[1].breed_cooldown == mob::BREEDING_COOLDOWN_TICKS - 1);
    assert(!mob::feed_mob(breed_store, 0, "minecraft:wheat")); // blocked during 6000t cooldown

    // Verify baby starts at -24000 ticks, feeding accelerates by 10%, and reaching 0 matures to adult
    assert(breed_store.mobs[2].baby);
    assert(breed_store.mobs[2].age_ticks == -mob::BABY_GROWTH_TICKS);
    assert(breed_store.mobs[2].age_ticks == -24000);
    assert(mob::feed_mob(breed_store, 2, "minecraft:wheat"));
    assert(breed_store.mobs[2].age_ticks == -21600); // 10% acceleration

    breed_store.mobs[2].age_ticks = -1;
    mob::tick_all(breed_store, w, pmgr, r);
    assert(!breed_store.mobs[2].baby && breed_store.mobs[2].age_ticks == 0);
}

fn test_neutral_anger_and_pack_retaliation() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 303);
    w.daytime = 6000;
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "Provoker", version::Edition.Java, 0.0, -60.0, 0.0, 0);
    let peid = pmgr.players[pidx].entity_id;
    var r = rng { 23 };

    // 1. Wolf pack anger (nearby wolf <=32b angered, far wolf >32b stays calm)
    var wolf_store = mob::Store {};
    let _ = mob::spawn_by_id(wolf_store, mob::MOB_WOLF, 4.0, -60.0, 0.0);
    let _ = mob::spawn_by_id(wolf_store, mob::MOB_WOLF, 12.0, -60.0, 0.0);
    let _ = mob::spawn_by_id(wolf_store, mob::MOB_WOLF, 50.0, -60.0, 0.0);
    mob::tick_all(wolf_store, w, pmgr, r);
    assert(wolf_store.mobs[0].target_entity_id == -1);
    assert(wolf_store.mobs[1].target_entity_id == -1);

    let _, _, _ = mob::damage_mob_by_attacker(wolf_store, 0, peid, 1.0, 0.0, 0.0);
    mob::tick_all(wolf_store, w, pmgr, r);
    assert(wolf_store.mobs[0].target_entity_id == peid);
    assert(wolf_store.mobs[1].target_entity_id == peid); // pack anger!
    assert(wolf_store.mobs[2].target_entity_id == -1);   // outside 32b radius

    // Anger expires after NEUTRAL_ANGER_TICKS (600)
    wolf_store.mobs[0].ai_tick = wolf_store.mobs[0].anger_expire_tick + 1;
    mob::tick_all(wolf_store, w, pmgr, r);
    assert(wolf_store.mobs[0].target_entity_id == -1 && !wolf_store.mobs[0].provoked);

    // 2. Zombified Piglin group anger
    var zp_store = mob::Store {};
    let _ = mob::spawn_by_id(zp_store, mob::MOB_ZOMBIFIED_PIGLIN, 4.0, -60.0, 0.0);
    let _ = mob::spawn_by_id(zp_store, mob::MOB_ZOMBIFIED_PIGLIN, 16.0, -60.0, 0.0);
    mob::tick_all(zp_store, w, pmgr, r);
    assert(zp_store.mobs[0].target_entity_id == -1 && zp_store.mobs[1].target_entity_id == -1);

    let _, _, _ = mob::damage_mob_by_attacker(zp_store, 0, peid, 2.0, 0.0, 0.0);
    mob::tick_all(zp_store, w, pmgr, r);
    assert(zp_store.mobs[0].target_entity_id == peid);
    assert(zp_store.mobs[1].target_entity_id == peid);

    // 3. Iron Golem neutral retaliation
    var ig_store = mob::Store {};
    let _ = mob::spawn_by_id(ig_store, mob::MOB_IRON_GOLEM, 5.0, -60.0, 0.0);
    mob::tick_all(ig_store, w, pmgr, r);
    assert(ig_store.mobs[0].target_entity_id == -1);
    let _, _, _ = mob::damage_mob_by_attacker(ig_store, 0, peid, 2.0, 0.0, 0.0);
    mob::tick_all(ig_store, w, pmgr, r);
    assert(ig_store.mobs[0].target_entity_id == peid);
}

fn test_hostile_ai_creeper_skeleton_spider_enderman() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 404);
    w.daytime = 18000; // night
    var r = rng { 31 };

    // 1. Creeper 30-tick fuse + cancel when player moves >7 blocks away
    var cr_store = mob::Store {};
    let _ = mob::spawn_by_id(cr_store, mob::MOB_CREEPER, 0.5, -60.0, 0.5);
    var cr_pmgr = player::Manager {};
    let cp = player::spawn_player(cr_pmgr, "Runner", version::Edition.Java, 2.0, -60.0, 0.5, 0);
    for _ in 10 { mob::tick_all(cr_store, w, cr_pmgr, r); }
    assert(cr_store.mobs[0].ai_state == mob::AIState.Fuse && cr_store.mobs[0].fuse_progress == 10);

    // Move player >7 blocks away -> fuse decays back to 0 and cancels
    cr_pmgr.players[cp].x = 12.0;
    for _ in 12 { mob::tick_all(cr_store, w, cr_pmgr, r); }
    assert(cr_store.mobs[0].fuse_progress == 0 && cr_store.mobs[0].alive);
    assert(cr_store.pending_explosions.len == 0);

    // Move player back within 2 blocks -> detonates after 30 ticks
    cr_pmgr.players[cp].x = cr_store.mobs[0].x + 1.5;
    cr_pmgr.players[cp].z = cr_store.mobs[0].z;
    for _ in 30 { mob::tick_all(cr_store, w, cr_pmgr, r); }
    assert(!cr_store.mobs[0].alive && cr_store.pending_explosions.len == 1);
    assert(cr_store.pending_explosions[0].power == 3.0);

    // 2. Skeleton bow strafe + arrow queue
    var sk_store = mob::Store {};
    let _ = mob::spawn_by_id(sk_store, mob::MOB_SKELETON, 0.5, -60.0, 0.5);
    var sk_pmgr = player::Manager {};
    let _ = player::spawn_player(sk_pmgr, "ArcherTarget", version::Edition.Java, 9.5, -60.0, 0.5, 0);
    let sz0 = sk_store.mobs[0].z;
    for _ in 25 { mob::tick_all(sk_store, w, sk_pmgr, r); }
    assert(sk_store.pending_projectiles.len >= 1);
    assert(sk_store.pending_projectiles[0].ranged_kind == mob::RANGED_ARROW);
    assert(abs(sk_store.mobs[0].z - sz0) > 0.1); // strafed sideways along Z!

    // 3. Spider leap at 3 blocks
    var sp_store = mob::Store {};
    let _ = mob::spawn_by_id(sp_store, mob::MOB_SPIDER, 0.5, -60.0, 0.5);
    var sp_pmgr = player::Manager {};
    let _ = player::spawn_player(sp_pmgr, "SpiderPrey", version::Edition.Java, 3.5, -60.0, 0.5, 0);
    mob::tick_all(sp_store, w, sp_pmgr, r);
    assert(!sp_store.mobs[0].on_ground && sp_store.mobs[0].vy > 0.3);

    // 4. Enderman teleport on water damage and on projectile dodge
    for wx in 18..23 {
        for wz in 18..23 {
            world::set_block(w, wx as i32, -60, wz as i32, blocks::WATER);
        }
    }
    var end_store = mob::Store {};
    let _ = mob::spawn_by_id(end_store, mob::MOB_ENDERMAN, 20.5, -60.0, 20.5);
    let empty_pmgr = player::Manager {};
    var emp = empty_pmgr;
    let ex0 = end_store.mobs[0].x;
    let ez0 = end_store.mobs[0].z;
    for _ in 20 { mob::tick_all(end_store, w, emp, r); }
    assert(end_store.mobs[0].health < 40.0);
    assert(end_store.mobs[0].x != ex0 || end_store.mobs[0].z != ez0); // teleported out of water!

    let px0 = end_store.mobs[0].x;
    let pz0 = end_store.mobs[0].z;
    assert(mob::try_enderman_dodge_projectile(end_store, 0, w, r));
    assert(end_store.mobs[0].x != px0 || end_store.mobs[0].z != pz0);
}

fn test_mob_caps_spawn_sphere_despawn_and_biomes() {
    // 1. Vanilla mob cap & spawn sphere constants
    assert(mobspawn::CAP_HOSTILE == 70);
    assert(mobspawn::CAP_CREATURE == 10);
    assert(mobspawn::CAP_AMBIENT == 15);
    assert(mobspawn::CAP_WATER == 5);
    assert(mobspawn::SPAWN_MIN_RADIUS == 24.0);
    assert(mobspawn::SPAWN_MAX_RADIUS == 128.0);
    assert(mobspawn::BIOME_DAPPLED_FOREST == 8);

    // 2. Category counting (Enderman & Zombified Piglin count as Hostile cap)
    var mstore = mob::Store {};
    let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE, 0.0, 4.0, 0.0);
    let _ = mob::spawn_by_id(mstore, mob::MOB_ENDERMAN, 2.0, 4.0, 0.0);
    let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIFIED_PIGLIN, 4.0, 4.0, 0.0);
    let _ = mob::spawn_by_id(mstore, mob::MOB_COW, 6.0, 4.0, 0.0);
    let _ = mob::spawn_by_id(mstore, mob::MOB_WOLF, 8.0, 4.0, 0.0);
    let h_cnt, c_cnt, a_cnt, w_cnt = mobspawn::count_by_category(mstore);
    assert(h_cnt == 3 && c_cnt == 2 && a_cnt == 0 && w_cnt == 0);

    // 3. 24-128 block spawn sphere across multiple players
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "P1", version::Edition.Java, 0.0, 4.0, 0.0, 0);
    let _ = player::spawn_player(pmgr, "P2", version::Edition.Java, 50.0, 4.0, 0.0, 0);
    assert(!mobspawn::within_spawn_sphere(pmgr, 10.0, 4.0, 0.0));  // <24 from P1
    assert(!mobspawn::within_spawn_sphere(pmgr, 40.0, 4.0, 0.0));  // <24 from P2
    assert(mobspawn::within_spawn_sphere(pmgr, 0.0, 4.0, 80.0));   // 80 from P1, >24 from P2
    assert(!mobspawn::within_spawn_sphere(pmgr, 0.0, 4.0, 200.0)); // >128 from both

    // 4. Overworld light level 0 hostile spawning check
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 505);
    let _ = world::ensure_chunk(w, 0, 0);
    // Open sky during day: sky light > 0 -> hostiles blocked
    assert(!mobspawn::can_hostile_spawn_at(w, 4, -60, 4, false));
    // Nighttime with block light 0 -> hostiles allowed
    assert(mobspawn::can_hostile_spawn_at(w, 4, -60, 4, true));

    // 5. Biome-aware species selection (Desert, Snowy, Dappled Forest idx 8, Nether, End)
    var r = rng { 77 };
    var saw_husk = false;
    var saw_stray = false;
    var saw_df_wolf_or_bee = false;
    var saw_nether_zp = false;
    for _ in 64 {
        if mobspawn::pick_hostile_species(r, terrain::BIOME_DESERT, blocks::SAND) == mob::MOB_HUSK {
            saw_husk = true;
        }
        if mobspawn::pick_hostile_species(r, terrain::BIOME_SNOWY_PLAINS, blocks::SNOW_BLOCK) == mob::MOB_STRAY {
            saw_stray = true;
        }
        let df_sp = mobspawn::pick_passive_species_for_biome(r, mobspawn::BIOME_DAPPLED_FOREST);
        if df_sp == mob::MOB_WOLF || df_sp == mob::MOB_BEE {
            saw_df_wolf_or_bee = true;
        }
        if mobspawn::pick_hostile_species(r, terrain::BIOME_NETHER_WASTES, blocks::STONE) == mob::MOB_ZOMBIFIED_PIGLIN {
            saw_nether_zp = true;
        }
        assert(mobspawn::pick_hostile_species(r, terrain::BIOME_THE_END, blocks::STONE) == mob::MOB_ENDERMAN);
    }
    assert(saw_husk && saw_stray && saw_df_wolf_or_bee && saw_nether_zp);

    // 6. Despawn radii: immediate >128b, random >32b after 600t, persistent & creatures exempt
    var dstore = mob::Store {};
    let _ = mob::spawn_by_id(dstore, mob::MOB_ZOMBIE, 200.0, 4.0, 0.0);    // 0: >128 -> immediate despawn
    let _ = mob::spawn_by_id(dstore, mob::MOB_ENDERMAN, 200.0, 4.0, 0.0);  // 1: >128 neutral monster -> immediate despawn
    let _ = mob::spawn_by_id(dstore, mob::MOB_ZOMBIE, 200.0, 4.0, 0.0);    // 2: persistent -> stays
    dstore.mobs[2].persistence_required = true;
    let _ = mob::spawn_by_id(dstore, mob::MOB_COW, 200.0, 4.0, 0.0);       // 3: creature -> stays
    let _ = mob::spawn_by_id(dstore, mob::MOB_ZOMBIE, 60.0, 4.0, 0.0);     // 4: 60b (>32, <=128) -> random after 600t
    var dpmgr = player::Manager {};
    let _ = player::spawn_player(dpmgr, "Anchor", version::Edition.Java, 0.0, 4.0, 0.0, 0);
    w.daytime = 18000;

    mob::tick_all(dstore, w, dpmgr, r);
    assert(!dstore.mobs[0].alive && dstore.mobs[0].despawn);
    assert(!dstore.mobs[1].alive && dstore.mobs[1].despawn);
    assert(dstore.mobs[2].alive);
    assert(dstore.mobs[3].alive);
    assert(dstore.mobs[4].alive && dstore.mobs[4].no_player_ticks == 1);

    // Advance past 600 idle ticks and verify random despawn eventually fires
    dstore.mobs[4].no_player_ticks = 600;
    var despawned_mid = false;
    for _ in 5000 {
        mob::tick_all(dstore, w, dpmgr, r);
        if !dstore.mobs[4].alive {
            despawned_mid = true;
            break;
        }
    }
    assert(despawned_mid);
}

fn test_astar_3d_doors_fluids_and_spatial_scratch() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 606);
    var sc = pathfind::AStarScratch {};
    let walk = pathfind::default_land_profile();

    // 1. 1-block jump-up succeeds with clear headroom
    world::set_block(w, 2, -60, 0, blocks::STONE);
    let up_ok = pathfind::find_path_with_scratch(w, 1, -60, 0, 2, -59, 0, 128, walk, sc);
    assert(up_ok.found && up_ok.nodes[up_ok.nodes.len - 1].y == -59);

    // 2. Ceiling overhang at (1, -58, 0) blocks 1-block jump-up from (1, -60, 0) directly onto (2, -59, 0)
    // Surround (1, -60, 0) on N/S/W so the only exit would be jumping up onto (2, -59, 0)
    world::set_block(w, 1, -58, 0, blocks::STONE);
    world::set_block(w, 0, -60, 0, blocks::STONE);
    world::set_block(w, 0, -59, 0, blocks::STONE);
    world::set_block(w, 1, -60, -1, blocks::STONE);
    world::set_block(w, 1, -59, -1, blocks::STONE);
    world::set_block(w, 1, -60, 1, blocks::STONE);
    world::set_block(w, 1, -59, 1, blocks::STONE);
    let up_blocked = pathfind::find_path_with_scratch(w, 1, -60, 0, 2, -59, 0, 64, walk, sc);
    assert(!up_blocked.found);

    // 3. Drop-down must NEVER phase through a solid wall at cur.y to reach a lower cave at cur.y-1
    // Build a 2-block-tall enclosed ring around (10, -60, 0) with a carved cave at (11, -61, 0) under wall (11, -60, 0)
    world::set_block(w, 11, -61, 0, blocks::AIR);
    world::set_block(w, 11, -62, 0, blocks::STONE);
    world::set_block(w, 11, -60, 0, blocks::STONE);
    world::set_block(w, 11, -59, 0, blocks::STONE);
    world::set_block(w, 9, -60, 0, blocks::STONE);
    world::set_block(w, 9, -59, 0, blocks::STONE);
    world::set_block(w, 10, -60, -1, blocks::STONE);
    world::set_block(w, 10, -59, -1, blocks::STONE);
    world::set_block(w, 10, -60, 1, blocks::STONE);
    world::set_block(w, 10, -59, 1, blocks::STONE);
    let drop_blocked = pathfind::find_path_with_scratch(w, 10, -60, 0, 11, -61, 0, 64, walk, sc);
    assert(!drop_blocked.found);

    // 4. Open drop-down (no wall at y=-60) succeeds cleanly
    world::set_block(w, 11, -60, 0, blocks::AIR);
    world::set_block(w, 11, -59, 0, blocks::AIR);
    let drop_ok = pathfind::find_path_with_scratch(w, 10, -60, 0, 11, -61, 0, 64, walk, sc);
    assert(drop_ok.found && drop_ok.nodes[drop_ok.nodes.len - 1].y == -61);

    // 5. Door check: wooden door passable for CanOpenDoors, iron door NOT passable
    let oak_door = blocks::id_by_name("minecraft:oak_door");
    let iron_door = blocks::id_by_name("minecraft:iron_door");
    if oak_door != blocks::AIR {
        assert(pathfind::is_door_block(oak_door));
    }
    if iron_door != blocks::AIR {
        assert(!pathfind::is_door_block(iron_door));
    }

    // 6. Lava avoidance on land profile
    for lz in -2..3 {
        world::set_block(w, 25, -61, lz as i32, blocks::LAVA);
        world::set_block(w, 25, -60, lz as i32, blocks::LAVA);
    }
    let lava_res = pathfind::find_path_with_scratch(w, 23, -60, 0, 27, -60, 0, 512, walk, sc);
    assert(lava_res.found);
    for wp in lava_res.nodes {
        assert(!(wp.x == 25 && wp.z >= -2 && wp.z <= 2));
    }

    // 7. Spatial scratch reuse across multiple invocations
    var scratch_next: i32[>..<] = [];
    for _ in 5 {
        var bodies: spatial::Body[2] = [
            spatial::Body { id: 1, x: 0.0, y: 4.0, z: 0.0, radius: 0.4 },
            spatial::Body { id: 2, x: 0.2, y: 4.0, z: 0.0, radius: 0.4 },
        ];
        spatial::resolve_pushes_with_scratch(bodies, scratch_next);
        assert(bodies[0].push_x < 0.0 && bodies[1].push_x > 0.0);
        assert(scratch_next.len == 2);
    }
}

fn test_mob_fall_damage_and_high_drop_zombie() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 707);
    w.daytime = 18000; // night so daylight burning does not confound fall damage
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "DiffBot", version::Edition.Java, 0.5, -60.0, 0.5, 0);
    pmgr.players[pidx].gamemode = 0; // survival
    var r = rng { 19 };

    // 1. Regression for zombie_vs_player_melee: zombie summoned 124 blocks above superflat floor
    //    must die from fall damage upon landing and deal 0 damage to the survival player below.
    var mstore = mob::Store {};
    let _ = mob::spawn_by_id(mstore, mob::MOB_ZOMBIE, 2.5, 64.0, 0.5);
    for _ in 100 {
        mob::tick_all(mstore, w, pmgr, r);
    }
    assert(!mstore.mobs[0].alive);
    assert(mstore.mobs[0].health == 0.0);
    assert(pmgr.players[pidx].health == 20.0);

    // 2. Non-lethal 6-block drop deals ceil(6.0 - 3.35) = 3.0 damage; safe 3-block drop deals 0.0.
    var drop_store = mob::Store {};
    let _ = mob::spawn_by_id(drop_store, mob::MOB_ZOMBIE, 10.5, -54.0, 0.5); // 6-block drop -> 17.0 HP
    let _ = mob::spawn_by_id(drop_store, mob::MOB_ZOMBIE, 15.5, -57.0, 0.5); // 3-block drop -> 20.0 HP
    let _ = mob::spawn_by_id(drop_store, mob::MOB_CHICKEN, 20.5, 64.0, 0.5); // fall-immune -> full HP
    world::set_block(w, 25, -60, 0, blocks::WATER);
    let _ = mob::spawn_by_id(drop_store, mob::MOB_ZOMBIE, 25.5, -40.0, 0.5); // lands in water -> 20.0 HP
    var empty_pmgr = player::Manager {};
    for _ in 60 {
        drop_store.mobs[0].x = 10.5;
        drop_store.mobs[0].z = 0.5;
        drop_store.mobs[1].x = 15.5;
        drop_store.mobs[1].z = 0.5;
        drop_store.mobs[2].x = 20.5;
        drop_store.mobs[2].z = 0.5;
        drop_store.mobs[3].x = 25.5;
        drop_store.mobs[3].z = 0.5;
        mob::tick_all(drop_store, w, empty_pmgr, r);
    }
    assert(drop_store.mobs[0].alive && drop_store.mobs[0].health == 17.0);
    assert(drop_store.mobs[1].alive && drop_store.mobs[1].health == 20.0);
    assert(drop_store.mobs[2].alive && drop_store.mobs[2].health == 4.0);
    assert(drop_store.mobs[3].alive && drop_store.mobs[3].health == 20.0);
}

fn test_water_physics_iron_golem_water_damage_and_vanilla_ai() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 808);
    w.daytime = 18000;
    var empty_pmgr = player::Manager {};
    var r = rng { 41 };

    // Build a 4-block-deep water pool (y = -60..-57) on top of superflat floor (y = -61)
    for wx in 0..9 {
        for wz in 0..9 {
            for wy in -60..-56 {
                world::set_block(w, wx as i32, wy as i32, wz as i32, blocks::WATER);
            }
        }
    }

    // 1. Standard land mob (Cow) rises gently to water surface and bobs without rocketing out.
    // 2. Iron Golem sinks to the underwater floor, walks on bottom, does NOT float, and does NOT drown.
    // 3. Aquatic mob (Drowned) swims underwater without bouncing out above the water surface.
    var pool_store = mob::Store {};
    let _ = mob::spawn_by_id(pool_store, mob::MOB_COW, 2.5, -59.5, 2.5);
    let _ = mob::spawn_by_id(pool_store, mob::MOB_IRON_GOLEM, 4.5, -57.5, 4.5);
    let _ = mob::spawn_by_id(pool_store, mob::MOB_DROWNED, 6.5, -57.5, 6.5);

    var cow_max_vy:    f64 = -10.0;
    var cow_max_y:     f64 = -100.0;
    var drowned_max_y: f64 = -100.0;
    for _ in 80 {
        pool_store.mobs[0].x = 2.5;
        pool_store.mobs[0].z = 2.5;
        pool_store.mobs[1].x = 4.5;
        pool_store.mobs[1].z = 4.5;
        pool_store.mobs[2].x = 6.5;
        pool_store.mobs[2].z = 6.5;
        mob::tick_all(pool_store, w, empty_pmgr, r);
        if pool_store.mobs[0].vy > cow_max_vy { cow_max_vy = pool_store.mobs[0].vy; }
        if pool_store.mobs[0].y > cow_max_y { cow_max_y = pool_store.mobs[0].y; }
        if pool_store.mobs[2].y > drowned_max_y { drowned_max_y = pool_store.mobs[2].y; }
    }
    // Cow floated near surface (-57..-56), never rocketed out
    assert(pool_store.mobs[0].y > -58.0 && cow_max_y < -55.8);
    assert(cow_max_vy <= mob::WATER_SWIM_MAX_VY + 0.001);
    // Iron Golem sank all the way to floor y = -60.0 and took 0 drowning damage
    assert(pool_store.mobs[1].y == -60.0 && pool_store.mobs[1].on_ground);
    assert(pool_store.mobs[1].health == 100.0 && pool_store.mobs[1].alive);
    // Drowned stayed submerged without bouncing out above water surface (-56.0)
    assert(drowned_max_y <= -56.5);

    // 4. Blaze in water takes 1.0 HP every 10 ticks (does NOT rocket out of water before taking damage)
    var blaze_store = mob::Store {};
    let _ = mob::spawn_by_id(blaze_store, mob::MOB_BLAZE, 4.5, -59.0, 4.5);
    for _ in 20 {
        blaze_store.mobs[0].x = 4.5;
        blaze_store.mobs[0].z = 4.5;
        mob::tick_all(blaze_store, w, empty_pmgr, r);
    }
    assert(blaze_store.mobs[0].health == 18.0);

    // 5. Blaze & Enderman take 1.0 HP every 10 ticks in rain, and Enderman teleports; Undead do NOT sunburn in rain
    w.daytime = 6000; // bright daylight
    w.weather_state.phase = weather::Phase.Rain;
    var rain_store = mob::Store {};
    let _ = mob::spawn_by_id(rain_store, mob::MOB_BLAZE, 20.5, -58.0, 20.5);
    let _ = mob::spawn_by_id(rain_store, mob::MOB_ENDERMAN, 25.5, -60.0, 20.5);
    let _ = mob::spawn_by_id(rain_store, mob::MOB_ZOMBIE, 30.5, -60.0, 20.5);
    rain_store.mobs[2].fire_ticks = 40; // pre-existing fire should be extinguished by rain
    let end_x0 = rain_store.mobs[1].x;
    let end_z0 = rain_store.mobs[1].z;
    for _ in 10 {
        mob::tick_all(rain_store, w, empty_pmgr, r);
    }
    assert(rain_store.mobs[0].health == 19.0);
    assert(rain_store.mobs[1].health == 39.0);
    assert(rain_store.mobs[1].x != end_x0 || rain_store.mobs[1].z != end_z0);
    assert(rain_store.mobs[2].health == 20.0 && rain_store.mobs[2].fire_ticks == 0);

    // 6. Close-range Skeleton (dist < min_range) still draws and fires while backing away
    w.weather_state.phase = weather::Phase.Clear;
    w.daytime = 18000;
    var close_sk = mob::Store {};
    let _ = mob::spawn_by_id(close_sk, mob::MOB_SKELETON, 40.5, -60.0, 40.5);
    var close_pmgr = player::Manager {};
    let _ = player::spawn_player(close_pmgr, "CloseTarget", version::Edition.Java, 43.0, -60.0, 40.5, 0);
    for _ in 25 {
        mob::tick_all(close_sk, w, close_pmgr, r);
    }
    assert(close_sk.pending_projectiles.len >= 1);
}

fn test_ai_goal_priority_and_mutex_flags() {
    // 1. Canonical GoalSpec priorities and mutex flag arbitration
    let sp_float = mob::goal_spec(mob::GoalKind.Float);
    let sp_panic = mob::goal_spec(mob::GoalKind.Panic);
    let sp_swell = mob::goal_spec(mob::GoalKind.Swell);
    let sp_melee = mob::goal_spec(mob::GoalKind.MeleeAttack);
    let sp_stroll = mob::goal_spec(mob::GoalKind.RandomStroll);
    let sp_look = mob::goal_spec(mob::GoalKind.LookAtPlayer);
    assert(sp_float.priority == 0 && sp_float.flags == mob::FLAG_JUMP);
    assert(sp_panic.priority == 1 && sp_panic.flags == (mob::FLAG_MOVE | mob::FLAG_LOOK));
    assert(sp_swell.priority == 2 && sp_swell.flags == (mob::FLAG_MOVE | mob::FLAG_LOOK));
    assert(sp_melee.priority == 3 && sp_melee.flags == (mob::FLAG_MOVE | mob::FLAG_LOOK));
    assert(sp_stroll.priority == 7 && sp_stroll.flags == mob::FLAG_MOVE);
    assert(sp_look.priority == 8 && sp_look.flags == mob::FLAG_LOOK);

    // Non-overlapping channels can coexist; overlapping channels are mutually exclusive
    assert(mob::can_acquire_flags(mob::FLAG_JUMP, mob::FLAG_MOVE | mob::FLAG_LOOK));
    assert(mob::can_acquire_flags(mob::FLAG_MOVE, mob::FLAG_LOOK));
    assert(!mob::can_acquire_flags(mob::FLAG_MOVE | mob::FLAG_LOOK, mob::FLAG_MOVE));
    assert(!mob::can_acquire_flags(mob::FLAG_MOVE | mob::FLAG_LOOK, mob::FLAG_LOOK));

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 901);
    w.daytime = 18000;
    var r = rng { 55 };

    // 2. Cow in water + panicked + tempting wheat nearby:
    //    FloatGoal (FLAG_JUMP) and PanicGoal (FLAG_MOVE|FLAG_LOOK) run concurrently,
    //    while TemptGoal (prio 5) and RandomStroll (prio 7) are blocked by mutex.
    for wx in 0..5 {
        for wz in 0..5 {
            world::set_block(w, wx as i32, -60, wz as i32, blocks::WATER);
        }
    }
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "WheatHolder", version::Edition.Java, 4.5, -60.0, 2.5, 0);
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: item::ITEM_WHEAT, count: 4 };
    pmgr.players[pidx].selected_slot = 0;

    var cow_store = mob::Store {};
    let _ = mob::spawn_by_id(cow_store, mob::MOB_COW, 2.5, -60.0, 2.5);
    let _, _, _ = mob::damage_mob_by_attacker(cow_store, 0, pmgr.players[pidx].entity_id, 1.0, 0.0, 0.0);
    mob::tick_all(cow_store, w, pmgr, r);
    assert((cow_store.mobs[0].active_flags & mob::FLAG_JUMP) != 0);
    assert((cow_store.mobs[0].active_flags & (mob::FLAG_MOVE | mob::FLAG_LOOK)) == (mob::FLAG_MOVE | mob::FLAG_LOOK));
    assert(cow_store.mobs[0].active_jump_goal == mob::GoalKind.Float);
    assert(cow_store.mobs[0].active_move_goal == mob::GoalKind.Panic);
    assert(cow_store.mobs[0].active_look_goal == mob::GoalKind.Panic);

    // Once panic expires, TemptGoal wins FLAG_MOVE|FLAG_LOOK over RandomStroll
    cow_store.mobs[0].panic_ticks = 0;
    cow_store.mobs[0].fire_ticks = 0;
    cow_store.mobs[0].x = 2.5;
    cow_store.mobs[0].z = 2.5;
    mob::tick_all(cow_store, w, pmgr, r);
    assert(cow_store.mobs[0].active_move_goal == mob::GoalKind.Tempt);
    assert(cow_store.mobs[0].active_look_goal == mob::GoalKind.Tempt);

    // 3. Creeper within 3 blocks: SwellGoal (prio 2) preempts MeleeAttackGoal (prio 3) and sets FLAG_TARGET
    var cr_store = mob::Store {};
    let _ = mob::spawn_by_id(cr_store, mob::MOB_CREEPER, 20.5, -60.0, 20.5);
    var cr_pmgr = player::Manager {};
    let _ = player::spawn_player(cr_pmgr, "TargetP", version::Edition.Java, 22.0, -60.0, 20.5, 0);
    mob::tick_all(cr_store, w, cr_pmgr, r);
    assert((cr_store.mobs[0].active_flags & mob::FLAG_TARGET) != 0);
    assert(cr_store.mobs[0].active_move_goal == mob::GoalKind.Swell);
    assert(cr_store.mobs[0].active_look_goal == mob::GoalKind.Swell);
}

fn test_brain_sensors_and_memory_expiration() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 902);
    w.daytime = 18000;
    var r = rng { 59 };

    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "BrainTester", version::Edition.Java, 0.5, -60.0, 0.5, 0);
    let peid = pmgr.players[pidx].entity_id;

    // 1. MEM_HURT_BY expires cleanly for hostile mobs after HURT_BY_FORGET_TICKS (100t)
    var zstore = mob::Store {};
    let _ = mob::spawn_by_id(zstore, mob::MOB_ZOMBIE, 10.5, -60.0, 0.5);
    let _, _, _ = mob::damage_mob_by_attacker(zstore, 0, peid, 2.0, 0.0, 0.0);
    assert(mob::has_memory_hurt_by(zstore.mobs[0]));
    assert(zstore.mobs[0].hurt_by_entity_id == peid);
    zstore.mobs[0].ai_tick = zstore.mobs[0].hurt_by_tick + mob::HURT_BY_FORGET_TICKS + 1;
    mob::tick_all(zstore, w, pmgr, r);
    assert(!mob::has_memory_hurt_by(zstore.mobs[0]));
    assert(zstore.mobs[0].hurt_by_entity_id == -1);

    // 2. MEM_ATTACK_TARGET & MEM_LAST_SEEN_POS expire when target switches to Creative or stays unseen >60t
    for _ in 4 { mob::tick_all(zstore, w, pmgr, r); }
    assert(zstore.mobs[0].target_entity_id == peid);
    assert(zstore.mobs[0].last_seen_expire_tick > zstore.mobs[0].ai_tick);
    assert((zstore.mobs[0].active_flags & mob::FLAG_TARGET) != 0);

    // Creative mode immediately invalidates target memory
    pmgr.players[pidx].gamemode = 1;
    mob::tick_all(zstore, w, pmgr, r);
    assert(zstore.mobs[0].target_entity_id == -1);
    assert((zstore.mobs[0].active_flags & mob::FLAG_TARGET) == 0);

    // Restore Survival, re-acquire target, then build an opaque wall between Zombie and Player
    pmgr.players[pidx].gamemode = 0;
    zstore.mobs[0].x = 10.5;
    zstore.mobs[0].z = 0.5;
    zstore.mobs[0].ai_tick = 3;
    mob::tick_all(zstore, w, pmgr, r);
    assert(zstore.mobs[0].target_entity_id == peid);
    for wz in -2..3 {
        world::set_block(w, 5, -60, wz as i32, blocks::STONE);
        world::set_block(w, 5, -59, wz as i32, blocks::STONE);
        world::set_block(w, 5, -58, wz as i32, blocks::STONE);
    }
    // Advance past TARGET_UNSEEN_TICKS (60t) with no LOS -> target memory expires cleanly
    zstore.mobs[0].ai_tick = zstore.mobs[0].last_seen_expire_tick + 1;
    mob::tick_all(zstore, w, pmgr, r);
    assert(zstore.mobs[0].target_entity_id == -1);

    // 3. Spectator player is excluded from proximity sensor & offline clears nearest_player_id
    pmgr.players[pidx].gamemode = 3;
    mob::tick_all(zstore, w, pmgr, r);
    assert(zstore.mobs[0].nearest_player_id == -1);
    pmgr.players[pidx].gamemode = 0;
    pmgr.players[pidx].online = false;
    mob::tick_all(zstore, w, pmgr, r);
    assert(zstore.mobs[0].nearest_player_id == -1);

    // 4. Enderman gaze sensor sets MEM_ANGRY_AT, which expires cleanly after GAZE_ANGER_TICKS (600t)
    pmgr.players[pidx].online = true;
    pmgr.players[pidx].x = 20.5;
    pmgr.players[pidx].y = -60.0;
    pmgr.players[pidx].z = 20.5;
    pmgr.players[pidx].yaw = -90.0; // looking +X toward Enderman at x=28.5
    pmgr.players[pidx].pitch = 0.0;
    var estore = mob::Store {};
    let _ = mob::spawn_by_id(estore, mob::MOB_ENDERMAN, 28.5, -60.0, 20.5);
    mob::tick_all(estore, w, pmgr, r);
    assert(mob::has_memory_anger(estore.mobs[0]));
    assert(estore.mobs[0].anger_target_id == peid);
    assert(estore.mobs[0].target_entity_id == peid);
    // Player looks away (+180 deg) and anger TTL expires
    pmgr.players[pidx].yaw = 90.0;
    estore.mobs[0].ai_tick = estore.mobs[0].anger_expire_tick + 1;
    mob::tick_all(estore, w, pmgr, r);
    assert(!mob::has_memory_anger(estore.mobs[0]));
    assert(estore.mobs[0].anger_target_id == -1);
    assert(estore.mobs[0].target_entity_id == -1);
}

fn test_astar_3d_node_costs_doors_fences_climbs_and_malus() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 903);
    var sc = pathfind::AStarScratch {};

    let walk = pathfind::default_land_profile();
    let door_opener = pathfind::nav_profile_for_species("minecraft:zombie");
    let swimmer = pathfind::nav_profile_for_species("minecraft:drowned");
    let water_avoider = pathfind::nav_profile_for_species("minecraft:enderman");
    let climber = pathfind::nav_profile_for_species("minecraft:spider");
    let fire_immune = pathfind::nav_profile_for_species("minecraft:wither_skeleton");

    // 1. Land, Water, Lava, Fire/Magma node costs & PathNodeType classification
    let land_cost, land_ok = pathfind::cell_cost_and_walkable(w, 0, -60, 0, walk, false);
    assert(land_ok && land_cost == 1.0);

    world::set_block(w, 2, -60, 0, blocks::WATER);
    let w_walk_cost, w_walk_ok = pathfind::cell_cost_and_walkable(w, 2, -60, 0, walk, false);
    let w_swim_cost, w_swim_ok = pathfind::cell_cost_and_walkable(w, 2, -60, 0, swimmer, false);
    let _, w_avoid_ok = pathfind::cell_cost_and_walkable(w, 2, -60, 0, water_avoider, false);
    assert(w_walk_ok && w_walk_cost == 9.0);
    assert(w_swim_ok && w_swim_cost == 1.0);
    assert(!w_avoid_ok);

    world::set_block(w, 4, -60, 0, blocks::LAVA);
    let _, lava_walk_ok = pathfind::cell_cost_and_walkable(w, 4, -60, 0, walk, false);
    let lava_fi_cost, lava_fi_ok = pathfind::cell_cost_and_walkable(w, 4, -60, 0, fire_immune, false);
    assert(!lava_walk_ok);
    assert(lava_fi_ok && lava_fi_cost == 9.0);

    world::set_block(w, 6, -61, 0, blocks::MAGMA_BLOCK);
    let magma_walk_cost, magma_walk_ok = pathfind::cell_cost_and_walkable(w, 6, -60, 0, walk, false);
    let magma_fi_cost, magma_fi_ok = pathfind::cell_cost_and_walkable(w, 6, -60, 0, fire_immune, false);
    assert(magma_walk_ok && magma_walk_cost == 17.0);
    assert(magma_fi_ok && magma_fi_cost == 1.0);

    // 2. Doors: open wooden/iron door passable for ALL; closed wooden door passable ONLY for CanOpenDoors (with malus);
    //    closed iron door blocked for ALL.
    let oak_open_l = blocks::id_by_state_str("minecraft:oak_door[facing=east,half=lower,hinge=left,open=true,powered=false]") as u16;
    let oak_open_u = blocks::id_by_state_str("minecraft:oak_door[facing=east,half=upper,hinge=left,open=true,powered=false]") as u16;
    let oak_closed_l = blocks::id_by_state_str("minecraft:oak_door[facing=east,half=lower,hinge=left,open=false,powered=false]") as u16;
    let oak_closed_u = blocks::id_by_state_str("minecraft:oak_door[facing=east,half=upper,hinge=left,open=false,powered=false]") as u16;
    let iron_open_l = blocks::id_by_state_str("minecraft:iron_door[facing=east,half=lower,hinge=left,open=true,powered=true]") as u16;
    let iron_open_u = blocks::id_by_state_str("minecraft:iron_door[facing=east,half=upper,hinge=left,open=true,powered=true]") as u16;
    let iron_closed_l = blocks::id_by_state_str("minecraft:iron_door[facing=east,half=lower,hinge=left,open=false,powered=false]") as u16;
    let iron_closed_u = blocks::id_by_state_str("minecraft:iron_door[facing=east,half=upper,hinge=left,open=false,powered=false]") as u16;

    world::set_block(w, 10, -60, 0, oak_open_l);
    world::set_block(w, 10, -59, 0, oak_open_u);
    let do_cost, do_ok = pathfind::cell_cost_and_walkable(w, 10, -60, 0, walk, false);
    assert(do_ok && do_cost == 1.0);

    world::set_block(w, 11, -60, 0, oak_closed_l);
    world::set_block(w, 11, -59, 0, oak_closed_u);
    let _, dc_walk_ok = pathfind::cell_cost_and_walkable(w, 11, -60, 0, walk, false);
    let dc_zomb_cost, dc_zomb_ok = pathfind::cell_cost_and_walkable(w, 11, -60, 0, door_opener, false);
    assert(!dc_walk_ok);
    assert(dc_zomb_ok && dc_zomb_cost > 1.0);

    world::set_block(w, 12, -60, 0, iron_open_l);
    world::set_block(w, 12, -59, 0, iron_open_u);
    let io_cost, io_ok = pathfind::cell_cost_and_walkable(w, 12, -60, 0, walk, false);
    assert(io_ok && io_cost == 1.0);

    world::set_block(w, 13, -60, 0, iron_closed_l);
    world::set_block(w, 13, -59, 0, iron_closed_u);
    let _, ic_walk_ok = pathfind::cell_cost_and_walkable(w, 13, -60, 0, walk, false);
    let _, ic_zomb_ok = pathfind::cell_cost_and_walkable(w, 13, -60, 0, door_opener, false);
    assert(!ic_walk_ok && !ic_zomb_ok);

    // 3. Fences, walls & closed fence gates are 1.5-block barriers (cannot step over); open fence gate is passable
    let oak_fence = blocks::id_by_name("minecraft:oak_fence");
    let cobble_wall = blocks::id_by_name("minecraft:cobblestone_wall");
    let gate_closed = blocks::id_by_state_str("minecraft:oak_fence_gate[facing=north,in_wall=false,open=false,powered=false]") as u16;
    let gate_open = blocks::id_by_state_str("minecraft:oak_fence_gate[facing=north,in_wall=false,open=true,powered=false]") as u16;
    assert(pathfind::classify_block(oak_open_l) == pathfind::PathNodeType.DoorOpen);
    assert(pathfind::classify_block(oak_closed_l) == pathfind::PathNodeType.DoorWoodClosed);
    assert(pathfind::classify_block(iron_closed_l) == pathfind::PathNodeType.DoorIronClosed);
    assert(pathfind::classify_block(oak_fence) == pathfind::PathNodeType.Fence);
    assert(pathfind::classify_block(cobble_wall) == pathfind::PathNodeType.Fence);
    assert(pathfind::classify_block(gate_closed) == pathfind::PathNodeType.Fence);
    assert(pathfind::classify_block(gate_open) == pathfind::PathNodeType.DoorOpen);
    assert(pathfind::classify_block(blocks::MAGMA_BLOCK) == pathfind::PathNodeType.DamageFire);
    assert(pathfind::classify_block(blocks::CACTUS) == pathfind::PathNodeType.DamageOther);
    // Build a closed fence pen around (20, -60, 10)
    for fx in 19..22 {
        world::set_block(w, fx as i32, -60, 9, oak_fence);
        world::set_block(w, fx as i32, -60, 11, oak_fence);
    }
    world::set_block(w, 19, -60, 10, oak_fence);
    world::set_block(w, 21, -60, 10, gate_closed);
    let pen_blocked = pathfind::find_path_with_scratch(w, 20, -60, 10, 23, -60, 10, 128, walk, sc);
    assert(!pen_blocked.found);

    // Open the fence gate -> mob walks right out
    world::set_block(w, 21, -60, 10, gate_open);
    let pen_open = pathfind::find_path_with_scratch(w, 20, -60, 10, 23, -60, 10, 128, walk, sc);
    assert(pen_open.found);

    // 4. Climbable ladder shaft (y=-60..-57) allows land mob to climb up; solid 3-block wall allows Spider (Climb) only
    let ladder = blocks::id_by_name("minecraft:ladder");
    // Enclosed 3-block pillar at (31, -60..-58, 10) with ladder on west face (30, -60..-58, 10)
    world::set_block(w, 31, -60, 10, blocks::STONE);
    world::set_block(w, 31, -59, 10, blocks::STONE);
    world::set_block(w, 31, -58, 10, blocks::STONE);
    world::set_block(w, 30, -60, 10, ladder);
    world::set_block(w, 30, -59, 10, ladder);
    world::set_block(w, 30, -58, 10, ladder);
    let ladder_res = pathfind::find_path_with_scratch(w, 29, -60, 10, 31, -57, 10, 256, walk, sc);
    assert(ladder_res.found && ladder_res.nodes[ladder_res.nodes.len - 1].y == -57);

    // Remove ladder: Walk mob cannot climb 3-block vertical pillar, Spider (Climb) CAN climb it
    world::set_block(w, 30, -60, 10, blocks::AIR);
    world::set_block(w, 30, -59, 10, blocks::AIR);
    world::set_block(w, 30, -58, 10, blocks::AIR);
    let wall_walk = pathfind::find_path_with_scratch(w, 29, -60, 10, 31, -57, 10, 256, walk, sc);
    let wall_spider = pathfind::find_path_with_scratch(w, 29, -60, 10, 31, -57, 10, 256, climber, sc);
    assert(!wall_walk.found);
    assert(wall_spider.found && wall_spider.nodes[wall_spider.nodes.len - 1].y == -57);

    // 5. LOS path smoothing must NOT string-pull through high-malus water puddle
    for wz in 19..22 {
        world::set_block(w, 40, -60, wz as i32, blocks::WATER);
    }
    let puddle_res = pathfind::find_path_with_scratch(w, 38, -60, 20, 42, -60, 20, 256, walk, sc);
    assert(puddle_res.found);
    for wp in puddle_res.nodes {
        assert(!(wp.x == 40 && wp.z >= 19 && wp.z <= 21));
    }
}

fn test_mb1_air_drag_lava_physics_step_height_and_pumpkin_gaze() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 904);
    w.daytime = 18000;
    var empty_pmgr = player::Manager {};
    var r = rng { 61 };

    // 1. Vanilla air gravity (-0.08) + vertical drag (* 0.98) -> exact terminal velocity -3.92 blocks/tick
    var grav_store = mob::Store {};
    let _ = mob::spawn_by_id(grav_store, mob::MOB_ZOMBIE, 0.5, 250.0, 0.5);
    grav_store.mobs[0].on_ground = false;
    let _ = mob::apply_gravity(grav_store, 0, mob::def_by_id(mob::MOB_ZOMBIE), w);
    assert(abs(grav_store.mobs[0].vy - (-0.08 * 0.98)) < 0.000001);
    for _ in 400 {
        grav_store.mobs[0].y = 250.0; // keep in open air to measure terminal velocity
        let _ = mob::apply_gravity(grav_store, 0, mob::def_by_id(mob::MOB_ZOMBIE), w);
    }
    assert(abs(grav_store.mobs[0].vy - (-3.92)) < 0.005);

    // 2. Vanilla lava physics (fall_distance *= 0.5, 0.5 drag, -0.02 gravity) & lava/fire damage
    world::set_block(w, 10, -60, 0, blocks::LAVA);
    world::set_block(w, 12, -60, 0, blocks::LAVA);
    var lava_store = mob::Store {};
    let _ = mob::spawn_by_id(lava_store, mob::MOB_ZOMBIE, 10.5, -59.8, 0.5);
    let _ = mob::spawn_by_id(lava_store, mob::MOB_WITHER_SKELETON, 12.5, -59.8, 0.5);
    lava_store.mobs[0].fall_distance = 10.0;
    mob::tick_all(lava_store, w, empty_pmgr, r);
    assert(lava_store.mobs[0].fall_distance == 5.0);
    assert(lava_store.mobs[0].health == 16.0); // 4.0 HP lava contact damage
    assert(lava_store.mobs[0].fire_ticks == mob::LAVA_FIRE_TICKS);
    assert(lava_store.mobs[1].health == 20.0); // fire-immune Wither Skeleton takes 0 lava damage

    // Move Zombie out of lava onto dry stone: fire_ticks continues burning 1.0 HP after 20 ticks
    lava_store.mobs[0].x = 15.5;
    lava_store.mobs[0].y = -60.0;
    lava_store.mobs[0].z = 0.5;
    lava_store.mobs[0].vy = 0.0;
    lava_store.mobs[0].on_ground = true;
    lava_store.mobs[0].fall_distance = 0.0;
    let hp_after_lava = lava_store.mobs[0].health;
    for _ in 20 {
        lava_store.mobs[0].x = 15.5;
        lava_store.mobs[0].z = 0.5;
        mob::tick_all(lava_store, w, empty_pmgr, r);
    }
    assert(lava_store.mobs[0].health == hp_after_lava - 1.0);

    // 3. Vanilla step-height: Horse & Iron Golem = 1.0 (direct step onto 1b ledge), Zombie = 0.6 (jumps)
    assert(mob::mob_step_height(mob::def_by_id(mob::MOB_HORSE)) == 1.0);
    assert(mob::mob_step_height(mob::def_by_id(mob::MOB_IRON_GOLEM)) == 1.0);
    assert(mob::mob_step_height(mob::def_by_id(mob::MOB_ZOMBIE)) == 0.6);
    world::set_block(w, 22, -60, 0, blocks::STONE);
    var step_store = mob::Store {};
    let _ = mob::spawn_by_id(step_store, mob::MOB_HORSE, 21.65, -60.0, 0.5);
    let _ = mob::spawn_by_id(step_store, mob::MOB_ZOMBIE, 21.65, -60.0, 0.5);
    mob::step_horizontal(step_store, 0, mob::def_by_id(mob::MOB_HORSE), w, 1.0, 0.0, 0.35, true);
    mob::step_horizontal(step_store, 1, mob::def_by_id(mob::MOB_ZOMBIE), w, 1.0, 0.0, 0.35, true);
    assert(step_store.mobs[0].y == -59.0 && step_store.mobs[0].on_ground);
    assert(!step_store.mobs[1].on_ground && step_store.mobs[1].vy > 0.3);

    // 4. Enderman carved pumpkin gaze immunity
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "PumpkinWatcher", version::Edition.Java, 30.5, -60.0, 30.5, 0);
    pmgr.players[pidx].yaw = -90.0; // looking +X at Enderman at x=38.5
    pmgr.players[pidx].pitch = 0.0;
    let pumpkin_id = item::id_by_name("minecraft:carved_pumpkin");
    assert(pumpkin_id != 0);
    pmgr.players[pidx].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: pumpkin_id, count: 1 };
    var end_store = mob::Store {};
    let _ = mob::spawn_by_id(end_store, mob::MOB_ENDERMAN, 38.5, -60.0, 30.5);
    mob::tick_all(end_store, w, pmgr, r);
    assert(end_store.mobs[0].target_entity_id == -1 && !mob::has_memory_anger(end_store.mobs[0]));

    // Remove carved pumpkin -> Enderman immediately aggravates
    pmgr.players[pidx].inventory[player::SLOT_HELMET] = item::ItemStack {};
    mob::tick_all(end_store, w, pmgr, r);
    assert(end_store.mobs[0].target_entity_id == pmgr.players[pidx].entity_id && mob::has_memory_anger(end_store.mobs[0]));

    // 5. GoalSelector completeness: SeekShadeGoal acquires GoalKind.SeekShade cleanly in daylight
    assert(mob::goal_spec(mob::GoalKind.FollowOwner).priority == 5);
    assert(mob::goal_spec(mob::GoalKind.SeekShade).priority == 6);
    assert(mob::goal_spec(mob::GoalKind.FollowParent).priority == 6);
    assert(mob::goal_spec(mob::GoalKind.EatGrass).priority == 6);
    w.daytime = 6000;
    world::set_block(w, 54, -56, 50, blocks::STONE); // shade roof 4 blocks east of (50, -60, 50)
    var shade_store = mob::Store {};
    let _ = mob::spawn_by_id(shade_store, mob::MOB_ZOMBIE, 50.5, -60.0, 50.5);
    mob::tick_all(shade_store, w, empty_pmgr, r);
    assert(shade_store.mobs[0].active_move_goal == mob::GoalKind.SeekShade);
    assert(shade_store.mobs[0].active_look_goal == mob::GoalKind.SeekShade);
}

fn test_mb2_danger_malus_unlit_campfire_step_down_and_zero_alloc_scratch() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 905);
    var sc = pathfind::AStarScratch {};
    let walk = pathfind::default_land_profile();
    let fire_immune = pathfind::nav_profile_for_species("minecraft:wither_skeleton");

    // 1. All 16 cactus age states classified as DamageOther & adjacent cells incur DANGER_OTHER (8.0)
    let aged_cactus: u16 = blocks::CACTUS + 7;
    assert(pathfind::classify_block(aged_cactus) == pathfind::PathNodeType.DamageOther);
    world::set_block(w, 10, -60, 0, aged_cactus);
    let _, cac_ok = pathfind::cell_cost_and_walkable(w, 10, -60, 0, walk, false);
    assert(!cac_ok);
    let adj_cac_cost, adj_cac_ok = pathfind::cell_cost_and_walkable(w, 11, -60, 0, walk, false);
    assert(adj_cac_ok && adj_cac_cost == 9.0); // 1.0 + DANGER_OTHER (8.0)

    // 2. Lit campfire = DamageFire (17.0) + adjacent DANGER_FIRE (9.0); unlit campfire = safe (1.0)
    let cf_lit = blocks::id_by_state_str("minecraft:campfire[facing=north,lit=true,signal_fire=false,waterlogged=false]") as u16;
    let cf_unlit = blocks::id_by_state_str("minecraft:campfire[facing=north,lit=false,signal_fire=false,waterlogged=false]") as u16;
    world::set_block(w, 20, -60, 0, cf_lit);
    world::set_block(w, 26, -60, 0, cf_unlit);
    assert(pathfind::classify_block(cf_lit) == pathfind::PathNodeType.DamageFire);
    assert(pathfind::classify_block(cf_unlit) != pathfind::PathNodeType.DamageFire);
    let adj_fire_walk, adj_fire_ok = pathfind::cell_cost_and_walkable(w, 21, -60, 0, walk, false);
    let adj_fire_fi, adj_fire_fi_ok = pathfind::cell_cost_and_walkable(w, 21, -60, 0, fire_immune, false);
    assert(adj_fire_ok && adj_fire_walk == 9.0);
    assert(adj_fire_fi_ok && adj_fire_fi == 1.0);

    // 3. Goal cell inside lethal lava is still blocked for non-fire-immune land mobs
    world::set_block(w, 30, -60, 0, blocks::LAVA);
    let _, lava_goal_ok = pathfind::cell_cost_and_walkable(w, 30, -60, 0, walk, true);
    assert(!lava_goal_ok);

    // 4. Vanilla MAX_STEP_DOWN == 3: 3-block drop allowed, 4-block cliff rejected
    assert(pathfind::MAX_STEP_DOWN == 3);
    // Platform at (40, -56, 0) standing on (40, -57, 0); drop to (41, -59, 0) = 3 blocks (allowed)
    world::set_block(w, 40, -57, 0, blocks::STONE);
    world::set_block(w, 41, -60, 0, blocks::STONE); // floor at y=-60 -> stand at y=-59 (dy = -3)
    let drop3 = pathfind::find_path_with_scratch(w, 40, -56, 0, 41, -59, 0, 64, walk, sc);
    assert(drop3.found);
    // Remove (41, -60, 0) so drop is now to superflat y=-60 (dy = -4) and surround other 3 sides so only (41) is open
    world::set_block(w, 41, -60, 0, blocks::AIR);
    world::set_block(w, 39, -56, 0, blocks::STONE);
    world::set_block(w, 39, -55, 0, blocks::STONE);
    world::set_block(w, 40, -56, -1, blocks::STONE);
    world::set_block(w, 40, -55, -1, blocks::STONE);
    world::set_block(w, 40, -56, 1, blocks::STONE);
    world::set_block(w, 40, -55, 1, blocks::STONE);
    let drop4 = pathfind::find_path_with_scratch(w, 40, -56, 0, 41, -60, 0, 64, walk, sc);
    assert(!drop4.found);

    // 5. Allocation-free find_path_into_scratch reuse over 50 consecutive calls: bounded scratch capacity
    var prev_slots: i64 = 0;
    for iter in 50 {
        let found, exp, _ = pathfind::find_path_into_scratch(w, 50, -60, 0, 58, -60, 4, 256, walk, sc);
        assert(found && exp > 0 && sc.smoothed.len >= 2);
        assert(sc.smoothed[0].x == 50 && sc.smoothed[sc.smoothed.len - 1].x == 58);
        if iter == 0 {
            prev_slots = sc.index.slots.len;
        } else {
            assert(sc.index.slots.len == prev_slots);
        }
    }
}

fn test_mb3_hostile_overworld_a() {
    // Husk deals 3.0 damage on Normal; Bogged bow cooldown 70t; Magma Cube dmg 4.0; Ghast XP 5; Slime HP exact size*size.
    assert(mob::def_by_id(mob::MOB_HUSK).attack_dmg == 3.0);
    assert(mob::def_by_id(mob::MOB_BOGGED).attack_cooldown == 70);
    assert(mob::def_by_id(mob::MOB_MAGMA_CUBE).attack_dmg == 4.0);
    assert(mob::def_by_id(mob::MOB_GHAST).xp_drop == 5);
    var s = mob::Store {};
    let _ = mob::spawn_with_options(s, mob::MOB_SLIME, 0.0, 64.0, 0.0, 1, false);
    let _ = mob::spawn_with_options(s, mob::MOB_SLIME, 2.0, 64.0, 0.0, 2, false);
    let _ = mob::spawn_with_options(s, mob::MOB_SLIME, 4.0, 64.0, 0.0, 4, false);
    assert(s.mobs[0].max_health == 1.0 && mob::slime_attack_damage(mob::MOB_SLIME, 1) == 0.0);
    assert(s.mobs[1].max_health == 4.0 && mob::slime_attack_damage(mob::MOB_SLIME, 2) == 2.0);
    assert(s.mobs[2].max_health == 16.0 && mob::slime_attack_damage(mob::MOB_SLIME, 4) == 4.0);
    assert(mob::slime_attack_damage(mob::MOB_MAGMA_CUBE, 4) == 6.0);

    // Zombie -> Drowned & Husk -> Zombie underwater conversion (600 + 300 ticks).
    var dc = mob::DrownConvertState { species: mob::MOB_HUSK };
    var converted = false;
    var next_sp: u8 = mob::MOB_HUSK;
    for _ in 900 {
        let c, sp = mob::tick_underwater_conversion(dc, true);
        if c { converted = true; next_sp = sp; }
    }
    assert(converted && next_sp == mob::MOB_ZOMBIE);
    for _ in 900 {
        let c, sp = mob::tick_underwater_conversion(dc, true);
        if c { next_sp = sp; }
    }
    assert(next_sp == mob::MOB_DROWNED);

    // Skeleton / Bogged intervals, Creeper charged explosion, Spider daytime neutral, Cave Spider poison.
    assert(mob::skeleton_attack_interval(mob::MOB_SKELETON, 2) == 40);
    assert(mob::skeleton_attack_interval(mob::MOB_SKELETON, 3) == 20);
    assert(mob::skeleton_attack_interval(mob::MOB_BOGGED, 2) == 70);
    var fuse:    i32 = 0;
    var exp_pwr: f32 = 0.0;
    for _ in 30 {
        let ok, p = mob::tick_creeper_fuse(fuse, 4.0, true, true);
        if ok { exp_pwr = p; }
    }
    assert(exp_pwr == 6.0);
    assert(!mob::is_spider_hostile(12, false) && mob::is_spider_hostile(12, true));
    assert(mob::cave_spider_poison_ticks(1) == 0 && mob::cave_spider_poison_ticks(2) == 140 && mob::cave_spider_poison_ticks(3) == 300);

    // Live AI/tick wiring: Skeleton Hard 20t cooldown, Tiny Slime 0 dmg, Cave Spider Easy=0 / Hard=300 poison.
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "hard", persistence: false }, 303);
    w.daytime = 18000;
    var r = rng { 77 };

    var sk_store = mob::Store {};
    let _ = mob::spawn_by_id(sk_store, mob::MOB_SKELETON, 0.5, -60.0, 0.5);
    var sk_pmgr = player::Manager {};
    let _ = player::spawn_player(sk_pmgr, "Target", version::Edition.Java, 8.5, -60.0, 0.5, 0);
    var fired_cd: i32 = 0;
    for _ in 30 {
        mob::tick_all(sk_store, w, sk_pmgr, r);
        if sk_store.pending_projectiles.len > 0 && fired_cd == 0 {
            fired_cd = sk_store.mobs[0].attack_cooldown;
        }
    }
    assert(fired_cd == 20);

    var sl_store = mob::Store {};
    let _ = mob::spawn_with_options(sl_store, mob::MOB_SLIME, 0.5, -60.0, 0.5, 1, false);
    var sl_pmgr = player::Manager {};
    let slp = player::spawn_player(sl_pmgr, "TinyTarget", version::Edition.Java, 1.0, -60.0, 0.5, 0);
    for _ in 5 { mob::tick_all(sl_store, w, sl_pmgr, r); }
    assert(sl_pmgr.players[slp].health == 20.0);

    var cs_store = mob::Store {};
    let _ = mob::spawn_by_id(cs_store, mob::MOB_CAVE_SPIDER, 0.5, -60.0, 0.5);
    var cs_pmgr = player::Manager {};
    let _ = player::spawn_player(cs_pmgr, "VenomTarget", version::Edition.Java, 1.0, -60.0, 0.5, 0);
    for _ in 5 { mob::tick_all(cs_store, w, cs_pmgr, r); }
    assert(cs_store.pending_hit_effects.len > 0 && cs_store.pending_hit_effects[0].ticks == 300);

    w.difficulty = 1; // Easy: Cave Spider must not inflict poison
    var cs_easy = mob::Store {};
    let _ = mob::spawn_by_id(cs_easy, mob::MOB_CAVE_SPIDER, 0.5, -60.0, 0.5);
    var cs_easy_pmgr = player::Manager {};
    let _ = player::spawn_player(cs_easy_pmgr, "EasyTarget", version::Edition.Java, 1.0, -60.0, 0.5, 0);
    for _ in 5 { mob::tick_all(cs_easy, w, cs_easy_pmgr, r); }
    assert(cs_easy.pending_hit_effects.len == 0);
}

fn test_mb4_hostile_overworld_b() {
    assert(!mob::enderman_is_stared_at(true, 1.0, 10.0, true));
    assert(mob::enderman_is_stared_at(false, 0.999, 10.0, true));
    var r = rng { 1234 };
    assert(mob::witch_choose_attack_potion(100.0, 20.0, false, false, false, r) == mob::WitchPotionKind.Slowness);
    assert(mob::witch_choose_attack_potion(16.0, 10.0, true, false, false, r) == mob::WitchPotionKind.Poison);
    assert(mob::phantom_can_spawn_for_player(72000, true, true));
    assert(!mob::phantom_can_spawn_for_player(71999, true, true));
    assert(mob::silverfish_in_call_range(10, 5, -10) && !mob::silverfish_in_call_range(11, 0, 0));
    assert(mob::breeze_deflects_projectile(true));

    var wa = mob::WardenAnger {};
    mob::warden_add_anger(wa, mob::WARDEN_ANGER_VIBRATION);
    assert(!mob::warden_is_agitated(wa));
    mob::warden_add_anger(wa, mob::WARDEN_ANGER_HURT);
    assert(wa.anger == 135 && mob::warden_is_agitated(wa));
    assert(mob::warden_can_sonic_boom(wa, 10.0, 5.0, 10.0));
    assert(!mob::warden_can_sonic_boom(wa, 16.0, 0.0, 0.0));
    wa.sonic_cooldown = 2;
    for _ in 20 { mob::tick_warden_anger(wa); }
    assert(wa.anger == 134 && wa.sonic_cooldown == 0);

    let gnorm, gmag = mob::guardian_laser_damage(2);
    assert(gnorm == 6.0 && gmag == 2.0);
    var rav = mob::RavagerState { stun_ticks: 40, roar_ticks: 20 };
    var roared = false;
    for _ in 60 {
        if mob::tick_ravager_stun(rav) { roared = true; }
    }
    assert(roared);
}

fn test_mb5_mb6_passive_shearing_milking_taming() {
    var r = rng { 77 };
    var sheared = false;
    let wool = mob::shear_sheep(sheared, r);
    assert(sheared && wool >= 1 && wool <= 3);
    assert(mob::shear_sheep(sheared, r) == 0);
    assert(mob::regrow_sheep_wool(sheared) && !sheared);
    assert(mob::can_milk_species(mob::MOB_COW, false) && !mob::can_milk_species(mob::MOB_COW, true));

    // Wolf taming -> 40 HP, Wolf armor 64 durability absorbs non-bypassing damage.
    var w = mob::TamedWolf {};
    var tamed = false;
    for _ in 30 {
        if mob::try_tame_wolf(w, 42, r) { tamed = true; break; }
    }
    assert(tamed && w.max_health == 40.0 && w.health == 40.0 && w.sitting);
    w.armor_durability = mob::WOLF_ARMOR_MAX_DUR;
    assert(mob::damage_tamed_wolf(w, 10.0, false) == 0.0 && w.armor_durability == 54 && w.health == 40.0);
    assert(mob::repair_wolf_armor(w, "minecraft:armadillo_scute") && w.armor_durability == 62);
    assert(!mob::repair_wolf_armor(w, "minecraft:iron_ingot"));
    assert(mob::damage_tamed_wolf(w, 5.0, true) == 5.0 && w.health == 35.0);

    // Frog biome variants & Armadillo scute brushing.
    assert(mob::frog_variant_for_temp(1.0) == mob::FrogVariant.Warm);
    assert(mob::frog_variant_for_temp(0.1) == mob::FrogVariant.Cold);
    assert(mob::frog_variant_for_temp(0.5) == mob::FrogVariant.Temperate);
    var arma = mob::ArmadilloState {};
    assert(mob::brush_armadillo(arma));
}

fn test_mb11_caps_despawn_slime_chunks_and_spawners() {
    assert(mobspawn::java_category_cap(mobspawn::CAP_MONSTER, 289) == 70);
    assert(mobspawn::java_category_cap(mobspawn::CAP_WATER_AMBIENT, 289) == 20);
    var r = rng { 99 };
    assert(mobspawn::should_despawn_mob(130.0 * 130.0, 0, false, r));
    assert(!mobspawn::should_despawn_mob(130.0 * 130.0, 0, true, r));
    assert(!mobspawn::should_despawn_mob(20.0 * 20.0, 1000, false, r));

    // Slime chunk LCG is deterministic and ~10% density.
    var slime_cnt: i32 = 0;
    for cx in 20 {
        for cz in 20 {
            if mobspawn::is_slime_chunk(123456789, cx as i32, cz as i32) { slime_cnt++; }
        }
    }
    assert(slime_cnt > 15 && slime_cnt < 75);

    // MonsterSpawner 16b range & max 6 nearby cap.
    var sp = mobspawn::MonsterSpawner { delay: 1 };
    assert(mobspawn::tick_monster_spawner(sp, 300.0, 0, r) == 0); // out of 16b range
    assert(mobspawn::tick_monster_spawner(sp, 100.0, 0, r) == 0); // delay 1 -> 0
    assert(mobspawn::tick_monster_spawner(sp, 100.0, 6, r) == 0); // capped at 6
    sp.delay = 0;
    assert(mobspawn::tick_monster_spawner(sp, 100.0, 2, r) == 4);

    // TrialSpawner player scaling & loot ejection + 36000t cooldown.
    var ts = mobspawn::TrialSpawner {};
    assert(mobspawn::trial_spawner_target_mobs(ts, 3) == 10);
    assert(mobspawn::trial_spawner_max_simultaneous(ts, 3) == 4);
    ts.spawned_total = 10;
    ts.killed_total = 10;
    assert(mobspawn::tick_trial_spawner_completion(ts, 3));
    assert(ts.loot_ejected && ts.cooldown_ticks == 36000);
}

fn test_mb12_mb13_loot_predicates_boats_and_mounts() {
    var r = rng { 55 };
    // MB12: doMobLoot=false drops nothing; on_fire smelts beef->cooked_beef; equipment drop rules.
    var drops: item::ItemStack[>..] = [];
    let xp0 = loot::eval_mob_loot_full(0, 0, true, true, false, 0, r, drops);
    assert(xp0 == 0 && drops.len == 0);
    let cooked_beef = loot::smelt_food_item(item::id_by_name("minecraft:beef"));
    assert(cooked_beef == item::id_by_name("minecraft:cooked_beef"));
    let baked_pot = loot::smelt_food_item(item::id_by_name("minecraft:potato"));
    assert(baked_pot == item::id_by_name("minecraft:baked_potato"));
    assert(loot::should_drop_equipment(true, 0, r));
    let xp_nonplayer = loot::eval_mob_loot_full(0, 0, false, false, true, 2, r, drops);
    assert(xp_nonplayer == 0);

    // MB13: 2-passenger boat (including second passenger lookup/dismount), chest boat 1-passenger limit, ice friction, 60t bubble column sink.
    boat::reset();
    let eid = boat::spawn(item::id_by_name("minecraft:oak_boat"), false, 0, 0.0, 64.0, 0.0, 0.0, boat::ORIGIN_JAVA);
    let bidx = boat::find_by_entity_id(eid);
    assert(boat::mount_passenger(bidx, 101, boat::ORIGIN_JAVA));
    assert(boat::mount_passenger(bidx, 102, boat::ORIGIN_JAVA));
    assert(boat::find_by_passenger(102) == bidx);
    assert(!boat::mount_passenger(bidx, 103, boat::ORIGIN_JAVA));
    assert(boat::passenger_count(bidx) == 2);
    assert(boat::dismount(bidx, 102, boat::ORIGIN_JAVA) && boat::passenger_count(bidx) == 1);
    assert(boat::mount_passenger(bidx, 102, boat::ORIGIN_JAVA) && boat::passenger_count(bidx) == 2);
    assert(boat::boat_surface_friction("minecraft:blue_ice") == 0.989);
    assert(boat::boat_surface_friction("minecraft:ice") == 0.98);
    var sank = false;
    for _ in 60 {
        if boat::tick_bubble_column(bidx, true) { sank = true; }
    }
    assert(sank && boat::passenger_count(bidx) == 0);

    // MB13: Horse jump bar, Pig/Strider boost, Camel dash.
    assert(minecart::horse_jump_scale(100) == 1.0);
    assert(abs(minecart::horse_jump_scale(45) - 0.6) < 0.0001);
    var mt = minecart::BoostableMount { max_riders: 2 };
    assert(minecart::trigger_stick_boost(mt, r));
    assert(minecart::tick_stick_boost(mt) == 1.15);
    assert(minecart::strider_move_speed(true, false) > minecart::strider_move_speed(false, false));
    assert(minecart::trigger_camel_dash(mt, true) && mt.dash_cooldown == 55);
    assert(!minecart::trigger_camel_dash(mt, true));
}

fn test_wired_piglin_wolf_boat_parity() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 910);
    var r = rng { 707 };
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "PiglinTester", version::Edition.Java, 0.5, -60.0, 0.5, 0);
    let peid = pmgr.players[pidx].entity_id;
    var s = mob::Store {};
    let pig_eid = mob::spawn_by_id(s, mob::MOB_PIGLIN, 4.5, -60.0, 0.5);
    let pig_idx = mob::find_by_entity_id(s, pig_eid);
    s.mobs[pig_idx].dim = world::DIM_NETHER;
    let gold_id = item::id_by_name("minecraft:gold_ingot");
    assert(mob::give_piglin_gold(s, pig_idx, gold_id));
    assert(s.mobs[pig_idx].admiring_gold);
    for _ in 120 { mob::tick_all(s, w, pmgr, r); }
    assert(!s.mobs[pig_idx].admiring_gold && s.mobs[pig_idx].barters_done == 1 && s.pending_barters.len == 1);
    assert(mob::notify_piglin_block_break(s, peid, 5.0, -60.0, 0.5, "minecraft:gold_block") == 0);
    let aggro_blk = mob::notify_piglin_block_break_dim(s, peid, 5.0, -60.0, 0.5, "minecraft:gold_block", world::DIM_NETHER);
    assert(aggro_blk == 1 && s.mobs[pig_idx].provoked && s.mobs[pig_idx].anger_target_id == peid);
    s.mobs[pig_idx].provoked = false; s.mobs[pig_idx].anger_target_id = -1;
    assert(mob::notify_piglin_container_open(s, peid, 5.0, -60.0, 0.5, "minecraft:chest") == 0);
    let aggro_cnt = mob::notify_piglin_container_open_dim(s, peid, 5.0, -60.0, 0.5, "minecraft:chest", world::DIM_NETHER);
    assert(aggro_cnt == 1 && s.mobs[pig_idx].provoked && s.mobs[pig_idx].anger_target_id == peid);
    s.mobs[pig_idx].dim = world::DIM_OVERWORLD; s.mobs[pig_idx].provoked = false; s.mobs[pig_idx].anger_target_id = -1;
    for _ in 305 { mob::tick_all(s, w, pmgr, r); }
    assert(s.mobs[pig_idx].species == mob::MOB_ZOMBIFIED_PIGLIN && s.mobs[pig_idx].max_health == 20.0);
    let wolf_eid = mob::spawn_by_id(s, mob::MOB_WOLF, 8.5, -60.0, 0.5);
    let widx = mob::find_by_entity_id(s, wolf_eid);
    var wolf_tamed = false;
    for _ in 30 { if mob::try_tame_wolf_in_store(s, widx, peid, r) { wolf_tamed = true; break; } }
    assert(wolf_tamed && s.mobs[widx].tamed && s.mobs[widx].owner_entity_id == peid && s.mobs[widx].sitting && s.mobs[widx].max_health == 40.0);
    boat::reset();
    let beid = boat::spawn(item::id_by_name("minecraft:oak_boat"), false, 0, 0.0, 64.0, 0.0, 0.0, boat::ORIGIN_JAVA);
    let bidx = boat::find_by_entity_id(beid);
    boat::g_sync_events.clear();
    assert(boat::mount_passenger(bidx, 201, boat::ORIGIN_JAVA));
    assert(boat::mount_passenger(bidx, 202, boat::ORIGIN_JAVA));
    assert(boat::g_sync_events.len >= 2);
}

fn test_wired_hostile_b_witch_and_enderman_parity() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 911);
    w.daytime = 18000;
    var r = rng { 808 };
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "WitchTarget", version::Edition.Java, 10.5, -60.0, 0.5, 0);
    var s = mob::Store {};
    let weid = mob::spawn_by_id(s, mob::MOB_WITCH, 0.5, -60.0, 0.5);
    let widx = mob::find_by_entity_id(s, weid);

    // 1. Witch attack potion: >= 8 blocks away (dist_sq >= 64) -> Slowness splash potion.
    for _ in 30 {
        s.mobs[widx].x = 0.5; s.mobs[widx].z = 0.5;
        mob::tick_all(s, w, pmgr, r);
        if s.pending_projectiles.len > 0 { break; }
    }
    assert(s.pending_projectiles.len >= 1);
    assert(s.pending_projectiles[0].ranged_kind == mob::RANGED_SPLASH_POTION);
    assert(s.pending_projectiles[0].effect_id == player::EFFECT_SLOWNESS && s.pending_projectiles[0].damage == 0.0);

    // 2. Witch attack potion: close (< 8 blocks), healthy (>= 8 HP), not poisoned -> Poison splash potion.
    s.pending_projectiles.clear();
    s.mobs[widx].attack_cooldown = 0;
    s.mobs[widx].draw_ticks = 0;
    pmgr.players[pidx].x = 5.5;
    for _ in 30 {
        s.mobs[widx].x = 0.5; s.mobs[widx].z = 0.5;
        mob::tick_all(s, w, pmgr, r);
        if s.pending_projectiles.len > 0 { break; }
    }
    assert(s.pending_projectiles.len >= 1);
    assert(s.pending_projectiles[0].effect_id == player::EFFECT_POISON && s.pending_projectiles[0].damage == 0.0);

    // 3. Witch attack potion: low HP (< 8 HP) at medium range (> 3 blocks) -> Harming (6.0 damage).
    s.pending_projectiles.clear();
    s.mobs[widx].attack_cooldown = 0;
    s.mobs[widx].draw_ticks = 0;
    pmgr.players[pidx].health = 6.0;
    for _ in 30 {
        s.mobs[widx].x = 0.5; s.mobs[widx].z = 0.5;
        mob::tick_all(s, w, pmgr, r);
        if s.pending_projectiles.len > 0 { break; }
    }
    assert(s.pending_projectiles.len >= 1);
    assert(s.pending_projectiles[0].effect_id == player::EFFECT_INSTANT_DAMAGE && s.pending_projectiles[0].damage == 6.0);

    // 4. Witch self-defense potions: FireResistance extinguishes fire, Healing restores HP.
    s.mobs[widx].fire_ticks = 200;
    var extinguished = false;
    for _ in 40 {
        mob::tick_all(s, w, pmgr, r);
        if s.mobs[widx].fire_ticks == 0 { extinguished = true; break; }
    }
    assert(extinguished);

    s.mobs[widx].health = 10.0;
    var healed = false;
    for _ in 80 {
        mob::tick_all(s, w, pmgr, r);
        if s.mobs[widx].health > 10.0 { healed = true; break; }
    }
    assert(healed && s.mobs[widx].health <= s.mobs[widx].max_health);

    // 5. Enderman gaze wired through enderman_is_stared_at: bare head triggers, carved pumpkin blocks.
    let eeid = mob::spawn_by_id(s, mob::MOB_ENDERMAN, 10.5, -60.0, 0.5);
    let eidx = mob::find_by_entity_id(s, eeid);
    pmgr.players[pidx].x = 0.5;
    pmgr.players[pidx].y = -60.0;
    pmgr.players[pidx].z = 0.5;
    pmgr.players[pidx].yaw = -90.0;
    pmgr.players[pidx].pitch = 0.0;
    assert(mob::find_staring_player(s.mobs[eidx], w, pmgr) == pidx);
    pmgr.players[pidx].inventory[player::SLOT_HELMET] = item::ItemStack { item_id: item::id_by_name("minecraft:carved_pumpkin"), count: 1 };
    assert(mob::find_staring_player(s.mobs[eidx], w, pmgr) == -1);
}

fn meta_has_seq(buf: u8[>..]&, pat: const u8[:]) -> bool {
    if pat.len == 0 || buf.len < pat.len { return false; }
    for i in 0..(buf.len - pat.len + 1) {
        var ok = true;
        for j in 0..pat.len {
            if buf[i + j] != pat[j] {
                ok = false;
                break;
            }
        }
        if ok { return true; }
    }
    return false;
}

fn test_java26_species_mob_metadata() {
    var wire: u8[>..] = [];

    // 1. Baby AgeableMob (Cow) & Baby Zombie: index 16, META_TYPE_BOOL (8), value 1
    var baby_cow = mob::MobEntity { entity_id: 101, species: mob::MOB_COW, is_living: true, health: 10.0, baby: true };
    java_packets::encode_mob_metadata(wire, baby_cow);
    let pat_baby: u8[3] = [16, 8, 1];
    assert(meta_has_seq(wire, pat_baby));
    assert(wire[wire.len - 1] == 0xFF);

    wire.clear();
    var baby_zombie = mob::MobEntity { entity_id: 102, species: mob::MOB_ZOMBIE, is_living: true, health: 20.0, baby: true };
    java_packets::encode_mob_metadata(wire, baby_zombie);
    assert(meta_has_seq(wire, pat_baby));

    // 2. Slime & MagmaCube size: index 16, META_TYPE_VARINT (1), value = size
    wire.clear();
    var slime = mob::MobEntity { entity_id: 103, species: mob::MOB_SLIME, is_living: true, size: 4, health: 16.0 };
    java_packets::encode_mob_metadata(wire, slime);
    let pat_slime4: u8[3] = [16, 1, 4];
    assert(meta_has_seq(wire, pat_slime4));

    wire.clear();
    var magma = mob::MobEntity { entity_id: 104, species: mob::MOB_MAGMA_CUBE, is_living: true, size: 2, health: 4.0 };
    java_packets::encode_mob_metadata(wire, magma);
    let pat_magma2: u8[3] = [16, 1, 2];
    assert(meta_has_seq(wire, pat_magma2));

    // 3. Creeper DATA_SWELL_DIR (index 16, VarInt: 1 swelling / -1 calm) + ignited (index 18, Bool)
    wire.clear();
    var creeper_calm = mob::MobEntity { entity_id: 105, species: mob::MOB_CREEPER, is_living: true, health: 20.0, fuse_progress: 0 };
    java_packets::encode_mob_metadata(wire, creeper_calm);
    var pat_swell_calm: u8[>..] = [];
    pat_swell_calm.push(16);
    codec::write_i32(pat_swell_calm, 1);
    codec::write_i32(pat_swell_calm, -1);
    pat_swell_calm.push(18);
    codec::write_i32(pat_swell_calm, 8);
    pat_swell_calm.push(0);
    assert(meta_has_seq(wire, pat_swell_calm));

    wire.clear();
    var creeper_swell = mob::MobEntity { entity_id: 106, species: mob::MOB_CREEPER, is_living: true, health: 20.0, fuse_progress: 12 };
    java_packets::encode_mob_metadata(wire, creeper_swell);
    let pat_swell_active: u8[6] = [16, 1, 1, 18, 8, 1];
    assert(meta_has_seq(wire, pat_swell_active));

    // 4. Sheared Sheep: index 18 (Java 26.3 AgeableMob.AGE_LOCKED = 17), META_TYPE_BYTE (0), value 0x10
    wire.clear();
    var sheep = mob::MobEntity { entity_id: 107, species: mob::MOB_SHEEP, is_living: true, health: 8.0, sheared: true };
    java_packets::encode_mob_metadata(wire, sheep);
    let pat_sheared: u8[3] = [18, 0, 0x10];
    assert(meta_has_seq(wire, pat_sheared));

    // 5. Wolf tamed (0x04) & tamed+sitting (0x05): index 18 (Java 26.3 AgeableMob.AGE_LOCKED = 17), META_TYPE_BYTE (0)
    wire.clear();
    var wolf_tamed = mob::MobEntity { entity_id: 108, species: mob::MOB_WOLF, is_living: true, health: 40.0, tamed: true, sitting: false };
    java_packets::encode_mob_metadata(wire, wolf_tamed);
    let pat_wolf_tamed: u8[3] = [18, 0, 0x04];
    assert(meta_has_seq(wire, pat_wolf_tamed));

    wire.clear();
    var wolf_sitting = mob::MobEntity { entity_id: 109, species: mob::MOB_WOLF, is_living: true, health: 40.0, tamed: true, sitting: true };
    java_packets::encode_mob_metadata(wire, wolf_sitting);
    let pat_wolf_sit: u8[3] = [18, 0, 0x05];
    assert(meta_has_seq(wire, pat_wolf_sit));

    // 6. Java 26.3 AgeableMob.AGE_LOCKED = 17 & AbstractHorse DATA_ID_FLAGS = 18 (0x02=TAME) + saddle equipment
    assert(java_packets::META_INDEX_AGEABLE_BABY == 16);
    assert(java_packets::META_INDEX_AGE_LOCKED == 17);
    assert(java_packets::META_INDEX_HORSE_FLAGS == 18);
    assert(java_packets::META_INDEX_SHEEP_WOOL == 18);
    assert(java_packets::META_INDEX_TAMEABLE_FLAGS == 18);
    assert(java_packets::META_INDEX_WOLF_ANGER_END_TIME == 22);
    wire.clear();
    var horse = mob::MobEntity { entity_id: 110, species: mob::MOB_HORSE, is_living: true, health: 22.0, tamed: true, saddled: true };
    java_packets::encode_horse_metadata(wire, horse);
    let pat_horse_tamed: u8[3] = [18, 0, 0x02];
    assert(meta_has_seq(wire, pat_horse_tamed));
}

fn test_java26_mob_equipment_and_attributes() {
    var wire: u8[>..] = [];

    // 1. Cow with no equipment emits no CB_PLAY_SET_EQUIPMENT packet.
    var cow = mob::MobEntity { entity_id: 201, species: mob::MOB_COW, is_living: true, max_health: 10.0, health: 10.0 };
    assert(!java_packets::encode_mob_equipment(wire, cow));
    assert(wire.len == 0);

    // 2. Skeleton emits default Bow on mainhand (slot 0, continuation bit 0) in CB_PLAY_SET_EQUIPMENT (104).
    var skel = mob::MobEntity { entity_id: 202, species: mob::MOB_SKELETON, is_living: true, max_health: 20.0, health: 20.0 };
    assert(java_packets::encode_mob_equipment(wire, skel));
    var off: i64 = 0;
    let pkt_len, n0, ok0 = codec::read_i32(wire, off);
    assert(ok0);
    off += n0;
    assert(off + pkt_len == wire.len);
    let pkt_id, n1, ok1 = codec::read_i32(wire, off);
    assert(ok1 && pkt_id == java_packets::CB_PLAY_SET_EQUIPMENT && pkt_id == 104);
    off += n1;
    let eid, n2, ok2 = codec::read_i32(wire, off);
    assert(ok2 && eid == 202);
    off += n2;
    assert(wire[off] == java_packets::EQUIP_SLOT_MAIN_HAND); // bit 7 == 0 (single entry)
    off += 1;
    let cnt, n3, ok3 = codec::read_i32(wire, off);
    assert(ok3 && cnt == 1);
    off += n3;
    let bow_id, n4, ok4 = codec::read_i32(wire, off);
    assert(ok4 && bow_id == item::id_by_name("minecraft:bow"));
    off += n4;
    let add_c, n5, ok5 = codec::read_i32(wire, off);
    let rem_c, n6, ok6 = codec::read_i32(wire, off + n5);
    assert(ok5 && ok6 && add_c == 0 && rem_c == 0);
    assert(off + n5 + n6 == wire.len);

    // 3. WitherSkeleton with has_helmet=true emits 2 entries: mainhand (0x80) stone_sword + head (0x05) iron_helmet.
    wire.clear();
    var ws = mob::MobEntity {
        entity_id:  203,
        species:    mob::MOB_WITHER_SKELETON,
        is_living:  true,
        max_health: 20.0,
        health:     20.0,
        has_helmet: true,
    };
    assert(java_packets::encode_mob_equipment(wire, ws));
    off = 0;
    let wlen, wn0, wok0 = codec::read_i32(wire, off);
    assert(wok0);
    off += wn0;
    assert(off + wlen == wire.len);
    let wpid, wn1, wok1 = codec::read_i32(wire, off);
    assert(wok1 && wpid == java_packets::CB_PLAY_SET_EQUIPMENT);
    off += wn1;
    let weid, wn2, wok2 = codec::read_i32(wire, off);
    assert(wok2 && weid == 203);
    off += wn2;
    assert(wire[off] == (java_packets::EQUIP_SLOT_MAIN_HAND | 0x80));
    off += 1;
    let _, wn3, _ = codec::read_i32(wire, off);
    off += wn3;
    let ws_item, wn4, wok4 = codec::read_i32(wire, off);
    assert(wok4 && ws_item == item::id_by_name("minecraft:stone_sword"));
    off += wn4 + 2; // 0 added + 0 removed components
    assert(wire[off] == java_packets::EQUIP_SLOT_HEAD); // bit 7 == 0 (final entry)
    off += 1;
    let _, wn5, _ = codec::read_i32(wire, off);
    off += wn5;
    let helm_item, wn6, wok6 = codec::read_i32(wire, off);
    assert(wok6 && helm_item == item::id_by_name("minecraft:iron_helmet"));
    assert(off + wn6 + 2 == wire.len);

    // 4. Zombie with explicit mainhand + offhand + chest + head emits 4 chained slots.
    wire.clear();
    var z = mob::MobEntity {
        entity_id:       204,
        species:         mob::MOB_ZOMBIE,
        is_living:       true,
        max_health:      20.0,
        health:          20.0,
        equip_main_hand: item::ITEM_IRON_SWORD,
        equip_off_hand:  item::ITEM_IRON_AXE,
        equip_chest:     item::ITEM_DIAMOND_CHESTPLATE,
        equip_head:      item::ITEM_DIAMOND_HELMET,
        scale:           1.5,
    };
    assert(java_packets::encode_mob_equipment(wire, z));
    off = 0;
    let zlen, zn0, zok0 = codec::read_i32(wire, off);
    assert(zok0);
    off += zn0;
    assert(off + zlen == wire.len);
    let zpid, zn1, _ = codec::read_i32(wire, off);
    assert(zpid == java_packets::CB_PLAY_SET_EQUIPMENT);
    off += zn1;
    let zeid, zn2, _ = codec::read_i32(wire, off);
    assert(zeid == 204);
    off += zn2;
    let expected_slots: u8[4] = [
        java_packets::EQUIP_SLOT_MAIN_HAND | 0x80,
        java_packets::EQUIP_SLOT_OFF_HAND | 0x80,
        java_packets::EQUIP_SLOT_CHEST | 0x80,
        java_packets::EQUIP_SLOT_HEAD,
    ];
    let expected_items: u16[4] = [
        item::ITEM_IRON_SWORD,
        item::ITEM_IRON_AXE,
        item::ITEM_DIAMOND_CHESTPLATE,
        item::ITEM_DIAMOND_HELMET,
    ];
    for si in 4 {
        assert(wire[off] == expected_slots[si]);
        off += 1;
        let scnt, sn0, sok0 = codec::read_i32(wire, off);
        assert(sok0 && scnt == 1);
        off += sn0;
        let sid, sn1, sok1 = codec::read_i32(wire, off);
        assert(sok1 && sid == expected_items[si]);
        off += sn1 + 2;
    }
    assert(off == wire.len);

    // 5. Mob Attributes encoding: Zombie emits max_health, move_speed, follow_range, attack_damage, armor (2.0), scale (1.5).
    wire.clear();
    java_packets::encode_mob_attributes(wire, z);
    off = 0;
    let alen, an0, aok0 = codec::read_i32(wire, off);
    assert(aok0);
    off += an0;
    assert(off + alen == wire.len);
    let apid, an1, _ = codec::read_i32(wire, off);
    assert(apid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES && apid == 134);
    off += an1;
    let aeid, an2, _ = codec::read_i32(wire, off);
    assert(aeid == 204);
    off += an2;
    let acnt, an3, _ = codec::read_i32(wire, off);
    assert(acnt == 6);
    off += an3;
    var saw_armor = false;
    var saw_follow = false;
    var saw_atk = false;
    var saw_scale = false;
    for _ in acnt {
        let aid, kn, kok = codec::read_i32(wire, off);
        assert(kok);
        off += kn;
        let base_val = binary::read_f64be(wire, off);
        off += 8;
        let mcnt, mn, mok = codec::read_i32(wire, off);
        assert(mok && mcnt == 0);
        off += mn;
        if aid == java_packets::ATTRIBUTE_ARMOR {
            assert(abs(base_val - 2.0) < 0.0001);
            saw_armor = true;
        } else if aid == java_packets::ATTRIBUTE_FOLLOW_RANGE {
            assert(base_val > 0.0);
            saw_follow = true;
        } else if aid == java_packets::ATTRIBUTE_ATTACK_DAMAGE {
            assert(base_val > 0.0);
            saw_atk = true;
        } else if aid == java_packets::ATTRIBUTE_SCALE {
            assert(abs(base_val - 1.5) < 0.0001);
            saw_scale = true;
        }
    }
    assert(off == wire.len);
    assert(saw_armor && saw_follow && saw_atk && saw_scale);

    // 6. IronGolem emits knockback_resistance=1.0; Bee emits flying_speed=0.6.
    wire.clear();
    var golem = mob::MobEntity { entity_id: 205, species: mob::MOB_IRON_GOLEM, is_living: true, max_health: 100.0, health: 100.0 };
    java_packets::encode_mob_attributes(wire, golem);
    off = 0;
    let _, gn0, _ = codec::read_i32(wire, off);
    off += gn0;
    let gpid, gn1, _ = codec::read_i32(wire, off);
    assert(gpid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES);
    off += gn1;
    let _, gn2, _ = codec::read_i32(wire, off);
    off += gn2;
    let gcnt, gn3, _ = codec::read_i32(wire, off);
    off += gn3;
    var saw_kb = false;
    for _ in gcnt {
        let aid, kn, _ = codec::read_i32(wire, off);
        off += kn;
        let base_val = binary::read_f64be(wire, off);
        off += 8;
        let _, mn, _ = codec::read_i32(wire, off);
        off += mn;
        if aid == java_packets::ATTRIBUTE_KNOCKBACK_RESISTANCE {
            assert(abs(base_val - 1.0) < 0.0001);
            saw_kb = true;
        }
    }
    assert(off == wire.len && saw_kb);

    wire.clear();
    var bee = mob::MobEntity { entity_id: 206, species: mob::MOB_BEE, is_living: true, max_health: 10.0, health: 10.0 };
    java_packets::encode_mob_attributes(wire, bee);
    off = 0;
    let _, bn0, _ = codec::read_i32(wire, off);
    off += bn0;
    let bpid, bn1, _ = codec::read_i32(wire, off);
    assert(bpid == java_packets::CB_PLAY_UPDATE_ATTRIBUTES);
    off += bn1;
    let _, bn2, _ = codec::read_i32(wire, off);
    off += bn2;
    let bcnt, bn3, _ = codec::read_i32(wire, off);
    off += bn3;
    var saw_fly = false;
    for _ in bcnt {
        let aid, kn, _ = codec::read_i32(wire, off);
        off += kn;
        let base_val = binary::read_f64be(wire, off);
        off += 8;
        let _, mn, _ = codec::read_i32(wire, off);
        off += mn;
        if aid == java_packets::ATTRIBUTE_FLYING_SPEED {
            assert(abs(base_val - 0.6) < 0.0001);
            saw_fly = true;
        }
    }
    assert(off == wire.len && saw_fly);
}

fn test_vp_w9_mb08_spawn_categories_and_despawn() {
    // 1. Canonical Java 26.3 SPAWN_CAT_* constants & base mob caps
    assert(mob::SPAWN_CAT_HOSTILE == 0);
    assert(mob::SPAWN_CAT_CREATURE == 1);
    assert(mob::SPAWN_CAT_AMBIENT == 2);
    assert(mob::SPAWN_CAT_WATER == 3);
    assert(mob::SPAWN_CAT_AXOLOTLS == 4);
    assert(mob::SPAWN_CAT_UNDERGROUND_WATER_CREATURE == 5);
    assert(mob::SPAWN_CAT_UNDERGROUND_WATER == 5);
    assert(mob::SPAWN_CAT_WATER_AMBIENT == 6);
    assert(mob::SPAWN_CAT_MISC == 7);

    assert(mob::spawn_category_base_cap(mob::SPAWN_CAT_HOSTILE) == 70);
    assert(mob::spawn_category_base_cap(mob::SPAWN_CAT_CREATURE) == 10);
    assert(mob::spawn_category_base_cap(mob::SPAWN_CAT_AMBIENT) == 15);
    assert(mob::spawn_category_base_cap(mob::SPAWN_CAT_WATER) == 5);
    assert(mob::spawn_category_base_cap(mob::SPAWN_CAT_AXOLOTLS) == 5);
    assert(mob::spawn_category_base_cap(mob::SPAWN_CAT_UNDERGROUND_WATER_CREATURE) == 5);
    assert(mob::spawn_category_base_cap(mob::SPAWN_CAT_WATER_AMBIENT) == 20);
    assert(mob::spawn_category_base_cap(mob::SPAWN_CAT_MISC) == 0);

    assert(mob::mob_cap_for_spawn_cat(mob::SPAWN_CAT_AXOLOTLS) == 5);
    assert(mob::mob_cap_for_spawn_cat(mob::SPAWN_CAT_UNDERGROUND_WATER_CREATURE) == 5);
    assert(mob::mob_cap_for_spawn_cat(mob::SPAWN_CAT_WATER_AMBIENT) == 20);
    assert(mob::mob_cap_for_spawn_cat(mob::SPAWN_CAT_MISC) == 0);

    assert(mob::java_mob_cap(70, 289) == 70);
    assert(mob::java_mob_cap(20, 289) == 20);
    assert(mob::java_mob_cap(5, 289) == 5);
    assert(mob::java_mob_cap(0, 289) == 0);
    assert(mob::java_mob_cap(70, 0) == 0);

    // 2. Instant despawn radii: 64m for WATER_AMBIENT, 128m for standard categories
    assert(abs(mob::instant_despawn_dist_for_cat(mob::SPAWN_CAT_WATER_AMBIENT) - 64.0) < 0.0001);
    assert(abs(mob::instant_despawn_dist_for_cat(mob::SPAWN_CAT_HOSTILE) - 128.0) < 0.0001);

    var r = rng { 20260908 };
    // Boundary at 64.0m (<= 4096.0) does not instant-despawn; > 64.0m instant-despawns WATER_AMBIENT only
    assert(!mobspawn::should_despawn_water_ambient(64.0 * 64.0, 0, false, r));
    assert(mobspawn::should_despawn_water_ambient(64.1 * 64.1, 0, false, r));
    assert(!mobspawn::should_despawn_water_ambient(64.1 * 64.1, 0, true, r));
    assert(!mobspawn::should_despawn_mob(64.1 * 64.1, 0, false, r));
    assert(mobspawn::should_despawn_mob(128.1 * 128.1, 0, false, r));

    var water_amb_def = mob::MobDef { spawn_cat: mob::SPAWN_CAT_WATER_AMBIENT };
    var fish = mob::MobEntity { species: mob::MOB_ZOMBIE, alive: true };
    assert(mob::despawn_system_with_dist(fish, water_amb_def, true, 65.0 * 65.0, r));
    assert(!fish.alive && fish.despawn);

    var misc_def = mob::MobDef { spawn_cat: mob::SPAWN_CAT_MISC };
    var misc_mob = mob::MobEntity { species: mob::MOB_VILLAGER, alive: true };
    assert(!mob::can_mob_naturally_despawn(misc_mob, misc_def));
    assert(!mob::despawn_system_with_dist(misc_mob, misc_def, true, 200.0 * 200.0, r));
    assert(misc_mob.alive && !misc_mob.despawn);

    // 3. Strict > 600 idle ticks soft despawn threshold (`Mob.checkDespawn`)
    for _ in 5000 {
        assert(!mobspawn::should_despawn_mob(40.0 * 40.0, 600, false, r));
    }
    var saw_soft_despawn = false;
    for _ in 5000 {
        if mobspawn::should_despawn_mob(40.0 * 40.0, 601, false, r) {
            saw_soft_despawn = true;
            break;
        }
    }
    assert(saw_soft_despawn);

    let hostile_def = mob::def_by_id(mob::MOB_ZOMBIE);
    var idle_z = mob::MobEntity { species: mob::MOB_ZOMBIE, alive: true, no_player_ticks: 599, target_entity_id: -1 };
    assert(!mob::despawn_system_with_dist(idle_z, hostile_def, true, 40.0 * 40.0, r));
    assert(idle_z.no_player_ticks == 600 && idle_z.alive);
    var despawned_after_600 = false;
    for _ in 8000 {
        if mob::despawn_system_with_dist(idle_z, hostile_def, true, 40.0 * 40.0, r) {
            despawned_after_600 = true;
            break;
        }
    }
    assert(despawned_after_600 && !idle_z.alive && idle_z.despawn);

    // 4. Category cap counting excludes persistent mobs and MISC species (villager/golems)
    var st = mob::Store {};
    let _ = mob::spawn_species_dim(st, mob::MobSpecies.Zombie, 0.5, 64.0, 0.5, world::DIM_OVERWORLD);
    let _ = mob::spawn_species_dim(st, mob::MobSpecies.Cow, 4.5, 64.0, 0.5, world::DIM_OVERWORLD);
    let _ = mob::spawn_species_dim(st, mob::MobSpecies.Villager, 8.5, 64.0, 0.5, world::DIM_OVERWORLD);
    let p_id = mob::spawn_species_dim(st, mob::MobSpecies.Zombie, 12.5, 64.0, 0.5, world::DIM_OVERWORLD);
    let p_idx = mob::find_by_entity_id(st, p_id);
    assert(p_idx >= 0);
    st.mobs[p_idx].persistence_required = true;
    let c_hostile, c_creature, c_ambient, c_water = mobspawn::count_by_category_dim(st, world::DIM_OVERWORLD);
    assert(c_hostile == 1 && c_creature == 1 && c_ambient == 0 && c_water == 0);
}

fn test_bh_r1_051_to_054_mob_despawn_rain_and_sunburn() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal", persistence: false }, 1607);
    w.daytime = 18000;
    var r = rng { 1607 };

    // BH-R1-051: Spectator (gamemode == 3) and dead (!alive) players do not prevent despawn
    // 1a. Normal tick path (spectator & dead within 16b, living survival player at 200b -> instant despawn)
    var st_norm = mob::Store {};
    let _ = mob::spawn_by_id(st_norm, mob::MOB_ZOMBIE, 0.5, -60.0, 0.5);
    var pmgr_norm = player::Manager {};
    let _ = player::spawn_player(pmgr_norm, "SpecNear", version::Edition.Java, 8.5, -60.0, 0.5, 0);
    pmgr_norm.players[0].gamemode = 3;
    let _ = player::spawn_player(pmgr_norm, "DeadNear", version::Edition.Java, 12.5, -60.0, 0.5, 0);
    pmgr_norm.players[1].alive = false;
    let _ = player::spawn_player(pmgr_norm, "AliveFar", version::Edition.Java, 200.5, -60.0, 0.5, 0);
    mob::tick_all(st_norm, w, pmgr_norm, r);
    assert(!st_norm.mobs[0].alive && st_norm.mobs[0].despawn);

    // 1b. Simulation-distance fast-path (>96b XZ: spectator at 105b, living survival player at 200b -> instant despawn)
    var st_fast = mob::Store {};
    let _ = mob::spawn_by_id(st_fast, mob::MOB_ZOMBIE, 0.5, -60.0, 0.5);
    var pmgr_fast = player::Manager {};
    let _ = player::spawn_player(pmgr_fast, "SpecSim", version::Edition.Java, 105.5, -60.0, 0.5, 0);
    pmgr_fast.players[0].gamemode = 3;
    let _ = player::spawn_player(pmgr_fast, "AliveFarFast", version::Edition.Java, 200.5, -60.0, 0.5, 0);
    mob::tick_all(st_fast, w, pmgr_fast, r);
    assert(!st_fast.mobs[0].alive && st_fast.mobs[0].despawn);

    // 1c. Soft despawn counter increments when spectator/dead are near and living player is 50b (>32b) away
    var st_soft = mob::Store {};
    let _ = mob::spawn_by_id(st_soft, mob::MOB_ZOMBIE, 0.5, -60.0, 0.5);
    var pmgr_soft = player::Manager {};
    let _ = player::spawn_player(pmgr_soft, "SpecClose", version::Edition.Java, 5.5, -60.0, 0.5, 0);
    pmgr_soft.players[0].gamemode = 3;
    let _ = player::spawn_player(pmgr_soft, "DeadClose", version::Edition.Java, 6.5, -60.0, 0.5, 0);
    pmgr_soft.players[1].alive = false;
    let _ = player::spawn_player(pmgr_soft, "AliveMid", version::Edition.Java, 50.5, -60.0, 0.5, 0);
    mob::tick_all(st_soft, w, pmgr_soft, r);
    assert(st_soft.mobs[0].alive && !st_soft.mobs[0].despawn && st_soft.mobs[0].no_player_ticks == 1);

    // 1d. Only spectator/dead players online -> no valid despawn player, mob stays alive
    var st_only = mob::Store {};
    let _ = mob::spawn_by_id(st_only, mob::MOB_ZOMBIE, 0.5, -60.0, 0.5);
    var pmgr_only = player::Manager {};
    let _ = player::spawn_player(pmgr_only, "SpecOnly", version::Edition.Java, 200.5, -60.0, 0.5, 0);
    pmgr_only.players[0].gamemode = 3;
    let _ = player::spawn_player(pmgr_only, "DeadOnly", version::Edition.Java, 200.5, -60.0, 0.5, 0);
    pmgr_only.players[1].alive = false;
    mob::tick_all(st_only, w, pmgr_only, r);
    assert(st_only.mobs[0].alive && !st_only.mobs[0].despawn && st_only.mobs[0].no_player_ticks == 0);

    // BH-R1-052: Active combat target does not reset no_player_ticks beyond 32 blocks
    let zdef = mob::def_by_id(mob::MOB_ZOMBIE);
    var targeted_z = mob::MobEntity { species: mob::MOB_ZOMBIE, alive: true, no_player_ticks: 0, target_entity_id: 42 };
    assert(!mob::despawn_system_with_dist(targeted_z, zdef, true, 40.0 * 40.0, r));
    assert(targeted_z.alive && targeted_z.no_player_ticks == 1);
    assert(!mob::despawn_system_with_dist(targeted_z, zdef, true, 20.0 * 20.0, r));
    assert(targeted_z.no_player_ticks == 0);

    // BH-R1-053: Biome precipitation gating in is_raining_at_dim (dry/snowy biomes do not hurt Enderman/Blaze)
    let _ = world::surface_y_dim(w, world::DIM_OVERWORLD, 8, 8);
    let _ = world::surface_y_dim(w, world::DIM_OVERWORLD, 24, 8);
    let _ = world::surface_y_dim(w, world::DIM_OVERWORLD, 40, 8);
    let c_snow = world::find_chunk_dim(w, world::DIM_OVERWORLD, 0, 0);
    let c_dry = world::find_chunk_dim(w, world::DIM_OVERWORLD, 1, 0);
    let c_rain = world::find_chunk_dim(w, world::DIM_OVERWORLD, 2, 0);
    assert(c_snow >= 0 && c_dry >= 0 && c_rain >= 0);
    chunk::fill_biomes(w.chunks[c_snow], terrain::BIOME_SNOWY_PLAINS);
    chunk::fill_biomes(w.chunks[c_dry], terrain::BIOME_DESERT);
    chunk::fill_biomes(w.chunks[c_rain], terrain::BIOME_CHERRY_GROVE);

    w.weather_state.phase = weather::Phase.Rain;
    w.daytime = 18000;
    assert(!mob::is_raining_at_dim(w, world::DIM_OVERWORLD, 8.5, -60.0, 8.5));
    assert(!mob::is_raining_at_dim(w, world::DIM_OVERWORLD, 24.5, -60.0, 8.5));
    assert(mob::is_raining_at_dim(w, world::DIM_OVERWORLD, 40.5, -60.0, 8.5));

    var empty_pmgr = player::Manager {};
    var bio_store = mob::Store {};
    let _ = mob::spawn_by_id(bio_store, mob::MOB_BLAZE, 8.5, -58.0, 8.5);
    let _ = mob::spawn_by_id(bio_store, mob::MOB_ENDERMAN, 6.5, -60.0, 8.5);
    let _ = mob::spawn_by_id(bio_store, mob::MOB_BLAZE, 24.5, -58.0, 8.5);
    let _ = mob::spawn_by_id(bio_store, mob::MOB_ENDERMAN, 22.5, -60.0, 8.5);
    let _ = mob::spawn_by_id(bio_store, mob::MOB_ZOMBIE, 10.5, -60.0, 8.5);
    let _ = mob::spawn_by_id(bio_store, mob::MOB_ZOMBIE, 26.5, -60.0, 8.5);
    let _ = mob::spawn_by_id(bio_store, mob::MOB_ZOMBIE, 40.5, -60.0, 8.5);
    bio_store.mobs[4].fire_ticks = 40;
    bio_store.mobs[5].fire_ticks = 40;
    bio_store.mobs[6].fire_ticks = 40;
    for _ in 10 {
        bio_store.mobs[0].x = 8.5;
        bio_store.mobs[0].z = 8.5;
        bio_store.mobs[1].x = 6.5;
        bio_store.mobs[1].z = 8.5;
        bio_store.mobs[2].x = 24.5;
        bio_store.mobs[2].z = 8.5;
        bio_store.mobs[3].x = 22.5;
        bio_store.mobs[3].z = 8.5;
        bio_store.mobs[4].x = 10.5;
        bio_store.mobs[4].z = 8.5;
        bio_store.mobs[5].x = 26.5;
        bio_store.mobs[5].z = 8.5;
        bio_store.mobs[6].x = 40.5;
        bio_store.mobs[6].z = 8.5;
        mob::tick_all(bio_store, w, empty_pmgr, r);
    }
    assert(bio_store.mobs[0].health == 20.0);
    assert(bio_store.mobs[1].health == 40.0);
    assert(bio_store.mobs[2].health == 20.0);
    assert(bio_store.mobs[3].health == 40.0);
    assert(bio_store.mobs[4].fire_ticks == 30);
    assert(bio_store.mobs[5].fire_ticks == 30);
    assert(bio_store.mobs[6].fire_ticks == 0);

    // BH-R1-054: 160-tick (8s) undead sunburn duration and skyDarken < 4 / thunder gate
    w.weather_state.phase = weather::Phase.Clear;
    w.daytime = 1000;
    var sun_store = mob::Store {};
    let _ = mob::spawn_by_id(sun_store, mob::MOB_ZOMBIE, 8.5, -60.0, 8.5);
    let _ = mob::spawn_by_id(sun_store, mob::MOB_ZOMBIE, 10.5, -60.0, 8.5);
    sun_store.mobs[1].equip_head = 1;
    mob::tick_all(sun_store, w, empty_pmgr, r);
    assert(sun_store.mobs[0].fire_ticks == 160);
    assert(sun_store.mobs[1].fire_ticks == 0);

    w.daytime = 12200;
    var dusk_burn = mob::Store {};
    let _ = mob::spawn_by_id(dusk_burn, mob::MOB_ZOMBIE, 8.5, -60.0, 8.5);
    mob::tick_all(dusk_burn, w, empty_pmgr, r);
    assert(dusk_burn.mobs[0].fire_ticks == 160);

    w.daytime = 12600;
    var dusk_safe = mob::Store {};
    let _ = mob::spawn_by_id(dusk_safe, mob::MOB_ZOMBIE, 8.5, -60.0, 8.5);
    mob::tick_all(dusk_safe, w, empty_pmgr, r);
    assert(dusk_safe.mobs[0].fire_ticks == 0);

    w.daytime = 6000;
    w.weather_state.phase = weather::Phase.Thunder;
    var thunder_safe = mob::Store {};
    let _ = mob::spawn_by_id(thunder_safe, mob::MOB_ZOMBIE, 24.5, -60.0, 8.5);
    mob::tick_all(thunder_safe, w, empty_pmgr, r);
    assert(thunder_safe.mobs[0].fire_ticks == 0);
}
