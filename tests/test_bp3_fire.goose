// Standalone deterministic tests for BP3: Java 26.3 fire spread, flammability tables,
// age progression (0..15), burnout, rain extinguish, soul fire, infiniburn, gamerules & Java LCG RNG.
import std;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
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

    // Bamboo mosaic (5, 20) & wither_rose (60, 100) & waterlogged flammable (0, 0) & TNT states
    let f_mosaic = fire::flammability_of(blocks::id_by_name("minecraft:bamboo_mosaic"));
    assert(f_mosaic.encouragement == 5 && f_mosaic.flammability == 20);
    let f_wither = fire::flammability_of(blocks::id_by_name("minecraft:wither_rose"));
    assert(f_wither.encouragement == 60 && f_wither.flammability == 100);
    let wl_slab = blocks::id_by_state_str("minecraft:oak_slab[type=bottom,waterlogged=true]");
    if wl_slab >= 0 {
        let f_wl = fire::flammability_of(wl_slab as u16);
        assert(f_wl.encouragement == 0 && f_wl.flammability == 0);
    }
    assert(fire::is_tnt_block(blocks::TNT));
    let tnt_unstable = blocks::id_by_state_str("minecraft:tnt[unstable=true]");
    if tnt_unstable >= 0 {
        assert(fire::is_tnt_block(tnt_unstable as u16));
    }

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

fn test_rain_snow_dry_shelter_and_humid_biomes() {
    // 1. Humid biome tag (#minecraft:increased_fire_burnout) and snowy/dry biome checks.
    assert(fire::is_humid_biome_name("minecraft:jungle"));
    assert(fire::is_humid_biome_name("minecraft:bamboo_jungle"));
    assert(fire::is_humid_biome_name("minecraft:swamp"));
    assert(fire::is_humid_biome_name("minecraft:mangrove_swamp"));
    assert(fire::is_humid_biome_name("minecraft:mushroom_fields"));
    assert(fire::is_humid_biome_name("minecraft:snowy_slopes"));
    assert(fire::is_humid_biome_name("minecraft:frozen_peaks"));
    assert(fire::is_humid_biome_name("minecraft:jagged_peaks"));
    assert(!fire::is_humid_biome_name("minecraft:plains"));
    assert(!fire::is_humid_biome_name("minecraft:desert"));

    assert(fire::is_snowy_biome_name("minecraft:snowy_plains"));
    assert(fire::is_snowy_biome_name("minecraft:frozen_peaks"));
    assert(fire::is_snowy_biome_name("minecraft:grove"));
    assert(!fire::is_snowy_biome_name("minecraft:cherry_grove"));
    assert(!fire::is_snowy_biome_name("minecraft:plains"));

    // 2. Snowy & dry biomes do NOT extinguish fire during rain; cherry_grove and plains DO; roofs shelter.
    var w = world::World {};
    init_test_world(w, 26305);
    weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);

    let c_snow = world::find_chunk_dim(w, world::DIM_OVERWORLD, 0, 0);
    let c_dry = world::find_chunk_dim(w, world::DIM_OVERWORLD, 1, 0);
    let c_cherry = world::find_chunk_dim(w, world::DIM_OVERWORLD, 2, 0);
    assert(c_snow >= 0 && c_dry >= 0 && c_cherry >= 0);
    chunk::fill_biomes(w.chunks[c_snow], terrain::BIOME_SNOWY_PLAINS);
    chunk::fill_biomes(w.chunks[c_dry], terrain::BIOME_DESERT);
    chunk::fill_biomes(w.chunks[c_cherry], terrain::BIOME_CHERRY_GROVE);

    assert(!fire::is_raining_at(w, world::DIM_OVERWORLD, 8, 64, 8));
    assert(!fire::is_raining_at(w, world::DIM_OVERWORLD, 24, 64, 8));
    assert(fire::is_raining_at(w, world::DIM_OVERWORLD, 40, 64, 8));

    // Sheltered fire under a stone roof in cherry_grove is not exposed to rain.
    world::set_block(w, 40, 68, 8, blocks::STONE);
    assert(!fire::is_raining_at(w, world::DIM_OVERWORLD, 40, 64, 8));

    // Fire on oak planks in snowy_plains survives rain check (never rain-extinguished at age=0).
    world::set_block(w, 8, 63, 8, blocks::OAK_PLANKS);
    world::set_block(w, 8, 64, 8, fire::fire_state_id(0, false, false, false, false, false));
    assert(!fire::is_near_rain(w, world::DIM_OVERWORLD, 8, 64, 8));
}

fn test_soul_fire_spread_conversion_and_unstable_tnt() {
    var w = world::World {};
    init_test_world(w, 26306);
    w.difficulty = 3;

    // 1. fire_state_with_age returns soul_fire when below is soul_sand or soul_soil.
    let soul_soil = blocks::id_by_name("minecraft:soul_soil");
    world::set_block(w, 8, 63, 8, blocks::SOUL_SAND);
    world::set_block(w, 9, 63, 8, soul_soil);
    world::set_block(w, 10, 63, 8, blocks::STONE);
    assert(fire::is_soul_fire(fire::fire_state_with_age(w, world::DIM_OVERWORLD, 8, 64, 8, 7)));
    assert(fire::is_soul_fire(fire::fire_state_with_age(w, world::DIM_OVERWORLD, 9, 64, 8, 7)));
    let nf = fire::fire_state_with_age(w, world::DIM_OVERWORLD, 10, 64, 8, 7);
    assert(fire::is_normal_fire(nf) && fire::fire_age(nf) == 7);

    // 2. Normal fire spreading into an air cell above soul_sand creates soul_fire.
    let hay = blocks::id_by_name("minecraft:hay_block");
    world::set_block(w, 16, 63, 16, hay);
    world::set_block(w, 17, 63, 16, blocks::SOUL_SAND);
    world::set_block(w, 18, 63, 16, hay);
    world::set_block(w, 18, 64, 16, hay);
    world::set_block(w, 16, 64, 16, fire::fire_state_id(0, false, false, false, false, false));

    let rules = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
    var players: fire::PlayerPos[>..]  = [];
    var tnt_out: fire::IgnitedTnt[>..] = [];
    var r = fire::java_rng_from_seed(26306);
    var saw_soul = false;
    for _ in 80 {
        world::set_block(w, 16, 63, 16, hay);
        world::set_block(w, 16, 64, 16, fire::fire_state_id(0, false, false, false, false, false));
        let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 16, 64, 16, r, rules, players, tnt_out);
        if fire::is_soul_fire(world::get_block(w, 17, 64, 16)) {
            saw_soul = true;
            break;
        }
    }
    assert(saw_soul);

    // 3. Unstable TNT state is also ignited by adjacent fire burnout.
    let tnt_u = blocks::id_by_state_str("minecraft:tnt[unstable=true]");
    if tnt_u >= 0 {
        world::set_block(w, 24, 63, 16, blocks::NETHERRACK);
        world::set_block(w, 25, 64, 16, tnt_u as u16);
        world::set_block(w, 24, 64, 16, fire::fire_state_id(0, false, false, false, false, false));
        tnt_out.clear();
        for _ in 60 {
            let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 24, 64, 16, r, rules, players, tnt_out);
            if tnt_out.len > 0 { break; }
        }
        assert(tnt_out.len > 0);
        assert(tnt_out[0].x == 25 && tnt_out[0].y == 64 && tnt_out[0].z == 16);
    }
}

fn test_spread_box_bounds_difficulty_and_rule_reschedule() {
    var w = world::World {};
    init_test_world(w, 26307);

    // 1. Rule-skipped fire still returns a valid reschedule delay (30..39) and does not extinguish.
    world::set_block(w, 8, 63, 8, blocks::STONE);
    world::set_block(w, 8, 64, 8, fire::fire_state_id(15, false, false, false, false, false));
    var r = fire::java_rng_from_seed(31415);
    var players: fire::PlayerPos[>..]  = [];
    var tnt_out: fire::IgnitedTnt[>..] = [];
    let rule_off = fire::FireRules { do_fire_tick: false, fire_spread_radius_around_player: 128 };
    let r_skip = fire::tick_fire_block(w, world::DIM_OVERWORLD, 8, 64, 8, r, rule_off, players, tnt_out);
    assert(r_skip.skipped_by_rule);
    assert(!r_skip.extinguished);
    assert(r_skip.next_delay_ticks >= 30 && r_skip.next_delay_ticks <= 39);
    assert(fire::is_normal_fire(world::get_block(w, 8, 64, 8)));

    // 2. Spread box bounds: dy=+4 is reachable, dy=+5 and dx=+2 are outside (-1..1 X/Z, -1..4 Y).
    let hay = blocks::id_by_name("minecraft:hay_block");
    world::set_block(w, 20, 63, 20, blocks::NETHERRACK);
    world::set_block(w, 20, 64, 20, fire::fire_state_id(0, false, false, false, false, false));
    // Place flammable fuel adjacent to (20, 68, 20) [dy=+4], (20, 69, 20) [dy=+5], and (22, 64, 20) [dx=+2].
    world::set_block(w, 21, 68, 20, hay);
    world::set_block(w, 21, 69, 20, hay);
    world::set_block(w, 23, 64, 20, hay);

    w.difficulty = 3;
    let rules_all = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
    var reached_dy4 = false;
    for _ in 250 {
        let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 20, 64, 20, r, rules_all, players, tnt_out);
        if fire::is_normal_fire(world::get_block(w, 20, 68, 20)) {
            reached_dy4 = true;
            world::set_block(w, 20, 68, 20, blocks::AIR);
        }
        // dy=+5 (20, 69, 20) and dx=+2 (22, 64, 20) must NEVER be directly ignited by (20, 64, 20).
        assert(!fire::is_normal_fire(world::get_block(w, 20, 69, 20)));
        assert(!fire::is_normal_fire(world::get_block(w, 22, 64, 20)));
    }
    assert(reached_dy4);

    // 3. Difficulty & humidity modifiers: Hard in Plains spreads more than Peaceful in Jungle.
    let c_plains = world::find_chunk_dim(w, world::DIM_OVERWORLD, 0, 1);
    let c_jungle = world::find_chunk_dim(w, world::DIM_OVERWORLD, 1, 1);
    assert(c_plains >= 0 && c_jungle >= 0);
    chunk::fill_biomes(w.chunks[c_plains], terrain::BIOME_PLAINS);
    chunk::fill_biomes(w.chunks[c_jungle], terrain::BIOME_JUNGLE);

    world::set_block(w, 8, 63, 24, blocks::NETHERRACK);
    world::set_block(w, 9, 63, 24, hay);
    world::set_block(w, 24, 63, 24, blocks::NETHERRACK);
    world::set_block(w, 25, 63, 24, hay);

    var hard_plains_spread:  i32 = 0;
    var peace_jungle_spread: i32 = 0;
    var r_hp = fire::java_rng_from_seed(98765);
    var r_pj = fire::java_rng_from_seed(98765);
    for _ in 400 {
        w.difficulty = 3;
        world::set_block(w, 8, 64, 24, fire::fire_state_id(0, false, false, false, false, false));
        world::set_block(w, 9, 64, 24, blocks::AIR);
        world::set_block(w, 9, 63, 24, hay);
        let rh = fire::tick_fire_block(w, world::DIM_OVERWORLD, 8, 64, 24, r_hp, rules_all, players, tnt_out);
        hard_plains_spread += rh.fires_spread;

        w.difficulty = 0;
        world::set_block(w, 24, 64, 24, fire::fire_state_id(0, false, false, false, false, false));
        world::set_block(w, 25, 64, 24, blocks::AIR);
        world::set_block(w, 25, 63, 24, hay);
        let rp = fire::tick_fire_block(w, world::DIM_OVERWORLD, 24, 64, 24, r_pj, rules_all, players, tnt_out);
        peace_jungle_spread += rp.fires_spread;
    }
    assert(hard_plains_spread > peace_jungle_spread);
}

fn main() {
    test_java_lcg_rng();
    test_flammability_table();
    test_age_progression_burnout_and_infiniburn();
    test_rain_extinguish();
    test_soul_fire();
    test_spread_tnt_and_gamerules();
    test_rain_snow_dry_shelter_and_humid_biomes();
    test_soul_fire_spread_conversion_and_unstable_tnt();
    test_spread_box_bounds_difficulty_and_rule_reschedule();
    print("[PASS] test_bp3_fire\n");
}
