// Standalone deterministic tests for BP3: Java 26.3 fire spread, flammability tables,
// age progression (0..15), burnout, rain extinguish, soul fire, infiniburn, gamerules & Java LCG RNG.
namespace test_bp3_fire;

import std;
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.weather;
import lw.world.world;
import lw.world.fire;

fn init_test_world(w: world::World&, seed: i64) {
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, seed);
    for cz in 3 {
        for cx in 3 {
            let _ = world::ensure_chunk(w, cx as i32, cz as i32);
        }
    }
}

fn test_java_lcg_rng() {
    // Verify determinism: identical seeds produce identical sequences.
    var r1 = fire::java_rng_from_seed(42);
    var r2 = fire::java_rng_from_seed(42);
    for _ in 32 {
        assert(fire::java_rng_next_int(r1, 100) == fire::java_rng_next_int(r2, 100));
    }

    // Verify exact java.util.Random(42).nextInt(100) first 3 outputs: 30, 63, 48.
    var rj = fire::java_rng_from_seed(42);
    assert(fire::java_rng_next_int(rj, 100) == 30);
    assert(fire::java_rng_next_int(rj, 100) == 63);
    assert(fire::java_rng_next_int(rj, 100) == 48);

    // Verify power-of-two bound and float bounds [0.0, 1.0) and fire tick delay [30, 39].
    var r3 = fire::java_rng_from_seed(26300);
    for _ in 64 {
        let p2 = fire::java_rng_next_int(r3, 16);
        assert(p2 >= 0 && p2 < 16);
        let f = fire::java_rng_next_float(r3);
        assert(f >= 0.0 && f < 1.0);
        let d = fire::next_fire_tick_delay(r3);
        assert(d >= 30 && d <= 39);
    }
}

fn test_flammability_table() {
    // Planks, slabs, stairs, fences: (5, 20)
    let f_planks = fire::flammability_of(blocks::OAK_PLANKS);
    assert(f_planks.encouragement == 5 && f_planks.flammability == 20);
    let f_spruce = fire::flammability_of(blocks::id_by_name("minecraft:spruce_planks"));
    assert(f_spruce.encouragement == 5 && f_spruce.flammability == 20);
    let f_fence = fire::flammability_of(blocks::id_by_name("minecraft:oak_fence"));
    assert(f_fence.encouragement == 5 && f_fence.flammability == 20);

    // Logs, wood, coal_block: (5, 5)
    let f_log = fire::flammability_of(blocks::OAK_LOG);
    assert(f_log.encouragement == 5 && f_log.flammability == 5);
    let f_coal = fire::flammability_of(blocks::id_by_name("minecraft:coal_block"));
    assert(f_coal.encouragement == 5 && f_coal.flammability == 5);

    // Leaves, wool, dried_kelp_block: (30, 60)
    let f_leaves = fire::flammability_of(blocks::OAK_LEAVES);
    assert(f_leaves.encouragement == 30 && f_leaves.flammability == 60);
    let f_wool = fire::flammability_of(blocks::id_by_name("minecraft:white_wool"));
    assert(f_wool.encouragement == 30 && f_wool.flammability == 60);
    let f_kelp = fire::flammability_of(blocks::id_by_name("minecraft:dried_kelp_block"));
    assert(f_kelp.encouragement == 30 && f_kelp.flammability == 60);

    // Hay block & wool carpet: (60, 20); moss carpet: (60, 100)
    let f_hay = fire::flammability_of(blocks::id_by_name("minecraft:hay_block"));
    assert(f_hay.encouragement == 60 && f_hay.flammability == 20);
    let f_carpet = fire::flammability_of(blocks::id_by_name("minecraft:red_carpet"));
    assert(f_carpet.encouragement == 60 && f_carpet.flammability == 20);
    let f_moss = fire::flammability_of(blocks::id_by_name("minecraft:moss_carpet"));
    assert(f_moss.encouragement == 60 && f_moss.flammability == 100);

    // TNT & vines: (15, 100)
    let f_tnt = fire::flammability_of(blocks::TNT);
    assert(f_tnt.encouragement == 15 && f_tnt.flammability == 100);
    let f_vine = fire::flammability_of(blocks::id_by_name("minecraft:vine"));
    assert(f_vine.encouragement == 15 && f_vine.flammability == 100);

    // Bookshelf & lectern: (30, 20); scaffolding & bamboo: (60, 60)
    let f_book = fire::flammability_of(blocks::id_by_name("minecraft:bookshelf"));
    assert(f_book.encouragement == 30 && f_book.flammability == 20);
    let f_scaf = fire::flammability_of(blocks::id_by_name("minecraft:scaffolding"));
    assert(f_scaf.encouragement == 60 && f_scaf.flammability == 60);

    // Grass & flowers: (60, 100)
    let f_grass = fire::flammability_of(blocks::SHORT_GRASS);
    assert(f_grass.encouragement == 60 && f_grass.flammability == 100);

    // Nether woods & non-flammables: (0, 0)
    assert(!fire::is_flammable(blocks::STONE));
    assert(!fire::is_flammable(blocks::NETHERRACK));
    assert(!fire::is_flammable(blocks::AIR));
    assert(!fire::is_flammable(blocks::id_by_name("minecraft:crimson_planks")));
    assert(!fire::is_flammable(blocks::id_by_name("minecraft:warped_stem")));
}

fn test_age_progression_burnout_and_infiniburn() {
    var w = world::World {};
    init_test_world(w, 26301);

    let rules = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
    var players: fire::PlayerPos[>..]  = [];
    var tnt_out: fire::IgnitedTnt[>..] = [];
    var r = fire::java_rng_from_seed(12345);

    // 1. Fire on stone with no flammable neighbors burns out once age > 3.
    world::set_block(w, 8, 63, 8, blocks::STONE);
    let f0 = fire::fire_state_id(0, false, false, false, false, false);
    assert(fire::is_normal_fire(f0));
    assert(fire::fire_age(f0) == 0);
    world::set_block(w, 8, 64, 8, f0);

    var saw_age_up = false;
    var burned_out = false;
    for _ in 40 {
        let res = fire::tick_fire_block(w, world::DIM_OVERWORLD, 8, 64, 8, r, rules, players, tnt_out);
        if res.age_changed { saw_age_up = true; }
        if res.extinguished {
            burned_out = true;
            break;
        }
    }
    assert(saw_age_up);
    assert(burned_out);
    assert(world::get_block(w, 8, 64, 8) == blocks::AIR);

    // 2. Infiniburn on netherrack and magma_block survives 100 ticks at age=15, even in rain.
    weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);
    world::set_block(w, 12, 63, 8, blocks::NETHERRACK);
    world::set_block(w, 14, 63, 8, blocks::MAGMA_BLOCK);
    let f15 = fire::fire_state_id(15, false, false, false, false, false);
    assert(fire::fire_age(f15) == 15);
    world::set_block(w, 12, 64, 8, f15);
    world::set_block(w, 14, 64, 8, f15);
    for _ in 100 {
        let r1 = fire::tick_fire_block(w, world::DIM_OVERWORLD, 12, 64, 8, r, rules, players, tnt_out);
        let r2 = fire::tick_fire_block(w, world::DIM_OVERWORLD, 14, 64, 8, r, rules, players, tnt_out);
        assert(!r1.extinguished);
        assert(!r2.extinguished);
    }
    assert(fire::is_normal_fire(world::get_block(w, 12, 64, 8)));
    assert(fire::is_normal_fire(world::get_block(w, 14, 64, 8)));

    // 3. Bedrock is infiniburn in DIM_END only.
    assert(fire::is_infiniburn_block(world::DIM_END, blocks::BEDROCK));
    assert(!fire::is_infiniburn_block(world::DIM_OVERWORLD, blocks::BEDROCK));
}

fn test_rain_extinguish() {
    var w = world::World {};
    init_test_world(w, 26302);
    weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);

    // Verify exact vanilla rain extinguish probability formula: 0.2 + age * 0.03.
    let p0 = fire::rain_extinguish_probability(0);
    let p15 = fire::rain_extinguish_probability(15);
    assert(p0 > 0.199 && p0 < 0.201);
    assert(p15 > 0.649 && p15 < 0.651);

    let rules = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
    var players: fire::PlayerPos[>..]  = [];
    var tnt_out: fire::IgnitedTnt[>..] = [];
    var r = fire::java_rng_from_seed(777);

    // Open-sky fire on oak planks in rain extinguishes rapidly.
    world::set_block(w, 16, 63, 16, blocks::OAK_PLANKS);
    world::set_block(w, 16, 64, 16, fire::fire_state_id(10, false, false, false, false, false));
    var ext = false;
    for _ in 25 {
        let res = fire::tick_fire_block(w, world::DIM_OVERWORLD, 16, 64, 16, r, rules, players, tnt_out);
        if res.extinguished {
            ext = true;
            break;
        }
    }
    assert(ext);
    assert(world::get_block(w, 16, 64, 16) == blocks::AIR);
}

fn test_soul_fire() {
    var w = world::World {};
    init_test_world(w, 26303);
    weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);

    let soul_soil = blocks::id_by_name("minecraft:soul_soil");
    assert(soul_soil != blocks::AIR);

    world::set_block(w, 20, 63, 20, blocks::SOUL_SAND);
    world::set_block(w, 21, 63, 20, blocks::OAK_PLANKS);
    world::set_block(w, 22, 63, 20, soul_soil);

    let sf1 = fire::resolve_ignition_state(w, world::DIM_OVERWORLD, 20, 64, 20);
    let sf2 = fire::resolve_ignition_state(w, world::DIM_OVERWORLD, 22, 64, 20);
    assert(fire::is_soul_fire(sf1));
    assert(fire::is_soul_fire(sf2));
    world::set_block(w, 20, 64, 20, sf1);
    world::set_block(w, 22, 64, 20, sf2);

    let rules = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
    var players: fire::PlayerPos[>..]  = [];
    var tnt_out: fire::IgnitedTnt[>..] = [];
    var r = fire::java_rng_from_seed(999);

    // Soul fire survives rain and never spreads to adjacent oak planks.
    for _ in 30 {
        let res = fire::tick_fire_block(w, world::DIM_OVERWORLD, 20, 64, 20, r, rules, players, tnt_out);
        assert(!res.extinguished);
        assert(res.fires_spread == 0);
    }
    assert(world::get_block(w, 21, 64, 20) == blocks::AIR);

    // Removing soul_sand below extinguishes soul fire on next tick.
    world::set_block(w, 20, 63, 20, blocks::STONE);
    let res_break = fire::tick_fire_block(w, world::DIM_OVERWORLD, 20, 64, 20, r, rules, players, tnt_out);
    assert(res_break.extinguished);
    assert(world::get_block(w, 20, 64, 20) == blocks::AIR);
}

fn test_spread_tnt_and_gamerules() {
    var w = world::World {};
    init_test_world(w, 26304);
    w.difficulty = 3; // hard

    // 1. Gamerule doFireTick=false and fire_spread_radius_around_player checks.
    var players: fire::PlayerPos[>..] = [];
    players.push(fire::PlayerPos { dim: world::DIM_OVERWORLD, x: 10, y: 64, z: 10 });

    let rule_off = fire::FireRules { do_fire_tick: false, fire_spread_radius_around_player: 128 };
    assert(!fire::is_fire_tick_allowed(rule_off, world::DIM_OVERWORLD, 10, 64, 10, players));

    let rule_zero = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: 0 };
    assert(!fire::is_fire_tick_allowed(rule_zero, world::DIM_OVERWORLD, 10, 64, 10, players));

    let rule_128 = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: 128 };
    assert(fire::is_fire_tick_allowed(rule_128, world::DIM_OVERWORLD, 50, 64, 10, players));
    assert(!fire::is_fire_tick_allowed(rule_128, world::DIM_OVERWORLD, 300, 64, 10, players));
    assert(!fire::is_fire_tick_allowed(rule_128, world::DIM_NETHER, 10, 64, 10, players));

    // 2. Fire spread over hay blocks + TNT ignition.
    let hay = blocks::id_by_name("minecraft:hay_block");
    for x in 8..13 {
        world::set_block(w, x as i32, 63, 10, hay);
    }
    world::set_block(w, 9, 64, 10, blocks::TNT);
    world::set_block(w, 10, 64, 10, fire::fire_state_id(0, false, false, false, false, false));

    var tnt_out: fire::IgnitedTnt[>..] = [];
    var r = fire::java_rng_from_seed(2026);
    var total_spread: i32 = 0;
    for _ in 60 {
        let cur = world::get_block(w, 10, 64, 10);
        if !fire::is_normal_fire(cur) {
            world::set_block(w, 10, 64, 10, fire::fire_state_id(0, false, false, false, false, false));
        }
        let res = fire::tick_fire_block(w, world::DIM_OVERWORLD, 10, 64, 10, r, rule_128, players, tnt_out);
        total_spread += res.fires_spread;
        if total_spread > 0 && tnt_out.len > 0 { break; }
    }
    assert(total_spread > 0);
    assert(tnt_out.len > 0);
    assert(tnt_out[0].x == 9 && tnt_out[0].y == 64 && tnt_out[0].z == 10);
}

fn run_all() {
    test_java_lcg_rng();
    test_flammability_table();
    test_age_progression_burnout_and_infiniburn();
    test_rain_extinguish();
    test_soul_fire();
    test_spread_tnt_and_gamerules();
    print("[PASS] test_bp3_fire\n");
}
