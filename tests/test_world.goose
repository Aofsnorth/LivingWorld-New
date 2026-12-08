// World tests: SteelMC/Overworld, Superflat Y=-64..-61, 3D biomes, 3x3 cross-chunk lighting,
// dimensions (Nether/End + outer islands), weather, hunger (40 foods + Hard 50-tick starvation),
// randomticks (loaded-chunk guard, leaf decay, farmland), redstone interact, crack/support BFS,
// mobspawn (Java/Bedrock), LWR2 zlib regions + quarantine, Anvil .mca (negative coords) & Bedrock subchunk.
namespace test_world;

import std;
import os;
import lw.core.config;
import lw.core.java_rng;
import lw.core.version;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.container;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.light;
import lw.world.weather;
import lw.world.hunger;
import lw.world.persistence;
import lw.world.world;
import lw.world.fire;
import lw.world.randomticks;
import lw.world.redstone;
import lw.world.interact;
import lw.world.fluid;
import lw.world.crack;
import lw.entity.mobspawn;
import lw.world.dimension;
import lw.world.convert;
import lw.entity.player;
import lw.entity.mob;
import lw.protocol.codec;
import lw.protocol.java_packets;

fn run_all() {
    test_terrain_and_chunk();
    test_nether_and_end_dimensions();
    test_lighting_3x3_and_bfs();
    test_weather_and_hunger();
    test_randomticks_redstone_and_support();
    test_disabled_random_ticks();
    test_grass_mycelium_java_rng_and_light();
    test_mobspawn_director();
    test_lwr2_region_and_anvil_roundtrip();
    test_world_ticks_events_and_eviction();
    test_failed_chunk_writes_stay_budgeted_and_loaded();
    test_safe_spawn_y_resolution();
    test_fluid_flow_mechanics();
    test_dripleaf_and_functional_blocks();
    test_paletted_section_compaction();
    test_steelmc_ffi_hardening_and_fallback();
    test_java_sparse_overworld_sky_mask();
    print("[PASS] test_world");
}

fn test_grass_mycelium_java_rng_and_light() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 26305);
    assert(w.java_rng.state == java_rng::from_seed(26305).state);

    let _ = world::ensure_chunk(w, 0, 0);
    world::set_daytime(w, 18000); // midnight -> sky_darkness == 11
    world::set_block(w, 6, -60, 6, blocks::GRASS_BLOCK);
    world::set_block(w, 6, -59, 6, blocks::AIR);
    world::set_block(w, 7, -60, 6, blocks::DIRT);
    world::set_block(w, 7, -59, 6, blocks::AIR);
    let _ = world::process_dirty_light(w, 8);
    assert(randomticks::max_local_raw_brightness(w, 6, -59, 6) == 4);

    // Night-time without block light: 0 w.java_rng draws, no spread.
    let st_night = w.java_rng.state;
    var r = rng { 42 };
    randomticks::tick_block(w, r, 6, -60, 6);
    assert(w.java_rng.state == st_night);

    // Add torch -> live process_dirty_light lifts brightness >= 9 -> consumes exact 12 w.java_rng draws.
    world::set_block(w, 6, -59, 5, blocks::TORCH);
    let _ = world::process_dirty_light(w, 8);
    assert(randomticks::max_local_raw_brightness(w, 6, -59, 6) >= 9);
    var jr_ref = w.java_rng;
    for _ in 4 {
        let _ = java_rng::next_int(jr_ref, 3);
        let _ = java_rng::next_int(jr_ref, 5);
        let _ = java_rng::next_int(jr_ref, 3);
    }
    randomticks::tick_block(w, r, 6, -60, 6);
    assert(w.java_rng.state == jr_ref.state);
}

fn test_disabled_random_ticks() {
    var w = world::World { seed: 42, is_superflat: true };
    world::set_block(w, 0, 100, 0, blocks::GRASS_BLOCK);
    world::set_block(w, 0, 101, 0, blocks::STONE);
    var a = rng { 12345 };
    var b = rng { 12345 };
    var out: randomticks::LeafDrop[>..] = [];
    let centers = [randomticks::PlayerChunk { cx: 0, cz: 0 }];
    randomticks::tick_world_collect_drops(w, a, 0, out);
    randomticks::tick_world_near_players_collect_drops(w, a, 0, centers, 8, out);
    assert(a.rand_int(65536) == b.rand_int(65536));
    assert(world::get_block(w, 0, 100, 0) == blocks::GRASS_BLOCK && out.len == 0);
}

fn test_terrain_and_chunk() {
    // Superflat Y=-64..-61 (SUPERFLAT_GROUND_Y=-61, SUPERFLAT_SPAWN_Y=-60)
    var sf = chunk::Chunk {};
    terrain::generate_superflat(sf, 0, 0);
    assert(chunk::get_block(sf, 0, -64, 0) == blocks::BEDROCK);
    assert(chunk::get_block(sf, 0, -63, 0) == blocks::DIRT);
    assert(chunk::get_block(sf, 0, -62, 0) == blocks::DIRT);
    assert(chunk::get_block(sf, 0, -61, 0) == blocks::GRASS_BLOCK);
    assert(chunk::get_block(sf, 0, -60, 0) == blocks::AIR);
    assert(chunk::surface_y(sf, 0, 0) == -61);
    assert(chunk::motion_blocking_y(sf, 0, 0) == -61);
    assert(chunk::get_biome_3d(sf, 8, 64, 8) == terrain::BIOME_PLAINS);

    // Overworld determinism (SteelMC when available, fallback otherwise)
    var c1 = chunk::Chunk {};
    var c2 = chunk::Chunk {};
    terrain::generate_overworld(c1, 987654321, 0, 0);
    terrain::generate_overworld(c2, 987654321, 0, 0);
    assert(c1.generated && c2.generated);
    assert(chunk::get_block(c1, 0, -64, 0) == blocks::BEDROCK);
    for i in 256 {
        assert(c1.heightmap[i] == c2.heightmap[i]);
        assert(c1.motion_blocking[i] == c2.motion_blocking[i]);
    }
    for i in chunk::BIOME_COUNT {
        assert(chunk::get_biome_cell(c1, i) == chunk::get_biome_cell(c2, i));
        assert(chunk::get_biome_cell(c1, i) < 67);
    }
    assert(chunk::non_air_count(c1) > 10000);
}

fn test_nether_and_end_dimensions() {
    let nspec = dimension::spec(dimension::DimensionKind.Nether);
    assert(nspec.id == "minecraft:the_nether" && nspec.coordinate_scale == 8.0);
    assert(dimension::dimension_id(dimension::DimensionKind.Overworld) == 0);
    assert(dimension::dimension_id(dimension::DimensionKind.Nether) == -1);
    assert(dimension::dimension_id(dimension::DimensionKind.End) == 1);

    let nx, nz = dimension::scale_coords(dimension::DimensionKind.Overworld, dimension::DimensionKind.Nether, 800.0, -160.0);
    assert(nx == 100.0 && nz == -20.0);
    let ox, oz = dimension::scale_coords(dimension::DimensionKind.Nether, dimension::DimensionKind.Overworld, 100.0, -20.0);
    assert(ox == 800.0 && oz == -160.0);

    let tid, tx, ty, tz = dimension::portal_transition(dimension::DimensionKind.Overworld, dimension::DimensionKind.End, 0.0, 64.0, 0.0);
    assert(tid == world::DIM_END && tx == 100.5 && ty == 49.0 && tz == 0.5);

    var nc = chunk::Chunk {};
    dimension::generate_nether(nc, 42, 0, 0);
    assert(chunk::get_block(nc, 0, 0, 0) == blocks::BEDROCK);
    assert(chunk::get_block(nc, 0, 127, 0) == blocks::BEDROCK);
    assert(chunk::get_biome_3d(nc, 4, 64, 4) == dimension::BIOME_NETHER_WASTES);

    var ec = chunk::Chunk {};
    dimension::generate_end(ec, 42, 0, 0);
    assert(chunk::non_air_count(ec) > 500);
    assert(chunk::get_biome_3d(ec, 4, 64, 4) == dimension::BIOME_THE_END);

    // 4x5 Obsidian Nether Portal frame validation at Y=4..8
    var pw = world::World {};
    world::init(pw, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    world::set_block(pw, 2, 4, 2, blocks::OBSIDIAN);
    world::set_block(pw, 3, 4, 2, blocks::OBSIDIAN);
    world::set_block(pw, 2, 8, 2, blocks::OBSIDIAN);
    world::set_block(pw, 3, 8, 2, blocks::OBSIDIAN);
    for dy in 3 {
        world::set_block(pw, 1, 5 + (dy as i32), 2, blocks::OBSIDIAN);
        world::set_block(pw, 4, 5 + (dy as i32), 2, blocks::OBSIDIAN);
    }
    assert(dimension::is_valid_nether_portal(pw, 2, 5, 2));
    world::set_block(pw, 4, 6, 2, blocks::AIR);
    assert(!dimension::is_valid_nether_portal(pw, 2, 5, 2));

    // Verify world::ensure_chunk_dim dispatches Nether & End generators independently of Overworld
    let ow_idx = world::ensure_chunk_dim(pw, world::DIM_OVERWORLD, 0, 0);
    let ne_idx = world::ensure_chunk_dim(pw, world::DIM_NETHER, 0, 0);
    let en_idx = world::ensure_chunk_dim(pw, world::DIM_END, 0, 0);
    assert(ow_idx != ne_idx && ne_idx != en_idx && ow_idx != en_idx);
    assert(world::get_block_dim(pw, world::DIM_NETHER, 0, 0, 0) == blocks::BEDROCK);
    assert(world::get_block_dim(pw, world::DIM_NETHER, 0, 127, 0) == blocks::BEDROCK);
    assert(chunk::get_biome_3d(pw.chunks[ne_idx], 4, 64, 4) == dimension::BIOME_NETHER_WASTES);
    assert(chunk::get_biome_3d(pw.chunks[en_idx], 4, 64, 4) == dimension::BIOME_THE_END);
    assert(world::get_block_dim(pw, world::DIM_END, 0, 56, 0) == blocks::END_STONE);
    assert(world::surface_y_dim(pw, world::DIM_END, 0, 0) >= 56);
}

fn test_lighting_3x3_and_bfs() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 0, 0);
    chunk::set_block(c, 8, 4, 8, blocks::TORCH);
    light::recompute_all(c);
    assert(chunk::get_block_light_idx(c, chunk::block_index(8, 4, 8)) == 14);
    assert(chunk::get_block_light_idx(c, chunk::block_index(9, 4, 8)) == 13);
    assert(chunk::get_block_light_idx(c, chunk::block_index(12, 4, 8)) == 10);
    assert(chunk::get_sky_light_idx(c, chunk::block_index(8, 100, 8)) == 15);
    assert(chunk::get_sky_light_idx(c, chunk::block_index(8, -64, 8)) == 0);

    // Cross-chunk 3x3 blocklight propagation across x=15 -> x=16 (chunk 0 -> chunk 1)
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 1);
    let _ = world::ensure_chunk(w, 0, 0);
    let _ = world::ensure_chunk(w, 1, 0);
    world::set_block(w, 15, 4, 8, blocks::TORCH);
    let _ = world::process_dirty_light(w, 8);
    assert(world::get_block_light_if_loaded(w, 15, 4, 8) == 14);
    assert(world::get_block_light_if_loaded(w, 16, 4, 8) == 13);
    assert(world::get_block_light_if_loaded(w, 17, 4, 8) == 12);
}

fn test_weather_and_hunger() {
    var r = rng { 7 };
    var ws = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 2 };
    assert(!weather::tick(ws, r));
    assert(weather::tick(ws, r) && weather::phase_name(ws.phase) == "rain");

    var hs = hunger::HungerState {};
    assert(hunger::can_sprint(hs));
    hunger::exhaust_move(hs, 45.0, true, false); // 4.5 exhaustion
    let res = hunger::tick(hs, 20.0, 20.0, 2);
    assert(res.changed && hs.saturation < 5.0);
    hs.food = 10;
    assert(hunger::eat_item(hs, item::ITEM_COOKED_BEEF));
    assert(hs.food == 18);

    // Hard-mode 80-tick starvation (Vanilla Java 26.3 FoodData.tick)
    var hs_hard = hunger::HungerState { food: 0, saturation: 0.0, exhaustion: 0.0, tick_timer: 0 };
    assert(!hunger::can_sprint(hs_hard));
    var dmg_ticks: i32 = 0;
    for t in 80 {
        let r2 = hunger::tick(hs_hard, 2.0, 20.0, 3);
        if r2.health_delta < 0.0 { dmg_ticks = (t as i32) + 1; }
    }
    assert(dmg_ticks == 80);
}

fn test_randomticks_redstone_and_support() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 11);

    // Random tick: ice next to torch melts to water
    world::set_block(w, 2, 4, 2, blocks::ICE);
    world::set_block(w, 3, 4, 2, blocks::TORCH);
    var r = rng { 3 };
    randomticks::tick_block(w, r, 2, 4, 2);
    assert(world::get_block(w, 2, 4, 2) == blocks::WATER);

    // Random tick: unsupported leaf decays when no log within 6 blocks & emits sapling/stick/apple drops over trials
    world::set_block(w, 12, 6, 12, blocks::OAK_LEAVES);
    randomticks::tick_block(w, r, 12, 6, 12);
    assert(world::get_block(w, 12, 6, 12) == blocks::AIR);
    var leaf_drops: randomticks::LeafDrop[>..] = [];
    for _ in 120 {
        world::set_block(w, 12, 6, 12, blocks::OAK_LEAVES);
        randomticks::tick_block_collect_drops(w, r, 12, 6, 12, leaf_drops);
    }
    assert(leaf_drops.len > 0);

    // Random tick: wheat crop over farmland advances age under sky light
    let wheat0_i = blocks::id_by_state_str("minecraft:wheat[age=0]");
    assert(wheat0_i >= 0);
    let wheat0 = wheat0_i as u16;
    world::set_block(w, 1, 3, 1, blocks::FARMLAND);
    world::set_block(w, 1, 4, 1, wheat0);
    for _ in 60 { randomticks::tick_block(w, r, 1, 4, 1); }
    assert(world::get_block(w, 1, 4, 1) != wheat0);

    // Fire: vanilla Java 26.3 fire ignores random ticks and extinguishes via scheduled fire::tick_fire_block
    let fire_id = blocks::id_by_name("minecraft:fire");
    assert(fire_id != blocks::AIR);
    world::set_block(w, 2, 4, 10, fire_id);
    for _ in 40 { randomticks::tick_block(w, r, 2, 4, 10); }
    assert(world::get_block(w, 2, 4, 10) == fire_id);
    var frng = fire::java_rng_from_seed(3);
    let frules = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
    let empty_players: fire::PlayerPos[>..] = [];
    var ignited_tnt: fire::IgnitedTnt[>..] = [];
    for _ in 40 {
        if world::get_block(w, 2, 4, 10) == blocks::AIR { break; }
        let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 2, 4, 10, frng, frules, empty_players, ignited_tnt);
    }
    assert(world::get_block(w, 2, 4, 10) == blocks::AIR);

    // Redstone: torch -> wire -> lamp lights lamp & powers adjacent TNT (both unstable=false & unstable=true, ICR-BP11-05)
    world::set_block(w, 5, -60, 5, blocks::REDSTONE_TORCH);
    world::set_block(w, 6, -60, 5, blocks::REDSTONE_WIRE);
    world::set_block(w, 7, -60, 5, blocks::REDSTONE_LAMP);
    world::set_block(w, 5, -60, 6, blocks::TNT);
    let tnt_u_i = blocks::id_by_state_str("minecraft:tnt[unstable=true]");
    assert(tnt_u_i >= 0);
    let tnt_unstable = tnt_u_i as u16;
    world::set_block(w, 5, -60, 4, tnt_unstable);
    var r_chg: redstone::ChangedBlock[>..] = [];
    var r_tnt: redstone::ChangedBlock[>..] = [];
    let updated = redstone::propagate_collect(w, 5, -60, 5, r_chg, r_tnt);
    assert(updated == 1 && r_chg.len == 2 && world::get_block(w, 7, -60, 5) == blocks::REDSTONE_LAMP_LIT && world::get_block(w, 6, -60, 5) != blocks::REDSTONE_WIRE);
    assert(r_tnt.len == 2);
    var saw_std_tnt = false;
    var saw_uns_tnt = false;
    for t in r_tnt {
        if t.x == 5 && t.y == -60 && t.z == 6 && t.state == blocks::TNT { saw_std_tnt = true; }
        if t.x == 5 && t.y == -60 && t.z == 4 && t.state == tnt_unstable { saw_uns_tnt = true; }
    }
    assert(saw_std_tnt && saw_uns_tnt);

    // Redstone interact: lever toggle
    let lever_off = blocks::id_by_name("minecraft:lever");
    if lever_off != blocks::AIR {
        world::set_block(w, 8, -60, 8, lever_off);
        assert(redstone::interact_block(w, 8, -60, 8));
        assert(world::get_block(w, 8, -60, 8) != lever_off);
    }

    // Redstone scheduled tick: stone button auto-releases after 20 ticks and turns off adjacent lamp
    let btn_off_i = blocks::id_by_state_str("minecraft:stone_button[face=wall,facing=north,powered=false]");
    assert(btn_off_i >= 0);
    let btn_off = btn_off_i as u16;
    world::set_block(w, 8, -60, 10, btn_off);
    world::set_block(w, 9, -60, 10, blocks::REDSTONE_LAMP);
    assert(redstone::interact_block(w, 8, -60, 10));
    assert(world::get_block(w, 8, -60, 10) != btn_off);
    assert(world::get_block(w, 9, -60, 10) == blocks::REDSTONE_LAMP_LIT);
    for _ in 19 {
        world::tick(w);
        let _ = redstone::tick_scheduled(w);
    }
    assert(world::get_block(w, 8, -60, 10) != btn_off);
    world::tick(w);
    assert(redstone::tick_scheduled(w) == 1);
    assert(world::get_block(w, 8, -60, 10) == btn_off);
    // Vanilla Java 26.3 redstone lamp has a 4-tick turn-off delay after unpowering
    for _ in 4 {
        world::tick(w);
        let _ = redstone::tick_scheduled(w);
    }
    assert(world::get_block(w, 9, -60, 10) == blocks::REDSTONE_LAMP);

    // ICR-W13-P07-01: tick_scheduled_with_containers fires persistent dropper on 4-tick schedule
    // and tick_all_hoppers_with_redstone transfers items between persistent chests.
    var cstore = container::Store {};
    let drop_east_i = blocks::id_by_state_str("minecraft:dropper[facing=east,triggered=false]");
    let rb_id = blocks::id_by_name("minecraft:redstone_block");
    let iron_id = item::id_by_name("minecraft:iron_ingot");
    assert(drop_east_i >= 0 && rb_id != blocks::AIR && iron_id != item::ITEM_AIR);
    world::set_block(w, 20, -60, 10, drop_east_i as u16);
    world::set_block(w, 21, -60, 10, blocks::CHEST);
    let did = container::ensure_dispenser(cstore, 20, -60, 10, true);
    let dst_cid = container::ensure_chest(cstore, 21, -60, 10);
    assert(did >= 0 && dst_cid >= 0);
    assert(container::dispenser_set_slot(cstore, did, 0, item::ItemStack { item_id: iron_id, count: 2 }));
    cstore.dirty = false;
    world::set_block(w, 19, -60, 10, rb_id);
    let _ = redstone::propagate_from(w, 19, -60, 10);
    for _ in 4 {
        world::tick(w);
        let _ = redstone::tick_scheduled_with_containers(w, cstore);
    }
    assert(cstore.dirty);
    assert(container::dispenser_get_slot(cstore, did, 0).count == 1);
    assert(cstore.chests[dst_cid].slots[0].item_id == iron_id);
    assert(cstore.chests[dst_cid].slots[0].count == 1);

    let hop_down_i = blocks::id_by_state_str("minecraft:hopper[enabled=true,facing=down]");
    assert(hop_down_i >= 0);
    world::set_block(w, 24, -58, 10, blocks::CHEST);
    world::set_block(w, 24, -59, 10, hop_down_i as u16);
    world::set_block(w, 24, -60, 10, blocks::CHEST);
    let hsrc = container::ensure_chest(cstore, 24, -58, 10);
    let hid = container::ensure_hopper(cstore, 24, -59, 10);
    let hdst = container::ensure_chest(cstore, 24, -60, 10);
    assert(hsrc >= 0 && hid >= 0 && hdst >= 0);
    cstore.chests[hsrc].slots[0] = item::ItemStack { item_id: iron_id, count: 3 };
    let moved_h = redstone::tick_all_hoppers_with_redstone(w, cstore);
    assert(moved_h >= 1);
    assert(cstore.chests[hsrc].slots[0].count == 2);

    // Support cascade: breaking stone under torch pops torch with exact coords
    world::set_block(w, 10, 4, 10, blocks::STONE);
    world::set_block(w, 10, 5, 10, blocks::TORCH);
    world::set_block(w, 10, 4, 10, blocks::AIR);
    var popped_list: crack::PoppedBlock[>..] = [];
    let popped = crack::cascade_support_break_collect(w, 10, 4, 10, popped_list);
    assert(popped == 1 && popped_list.len == 1 && popped_list[0].x == 10 && popped_list[0].y == 5 && popped_list[0].z == 10 && popped_list[0].old_state == blocks::TORCH);
    assert(world::get_block(w, 10, 5, 10) == blocks::AIR);

    // Support cascade: wall-mounted ladder pops at exact side coordinate (not y+1!)
    let ladder_id = blocks::id_by_name("minecraft:ladder");
    if ladder_id != blocks::AIR {
        world::set_block(w, 12, 4, 12, blocks::STONE);
        world::set_block(w, 12, 5, 12, blocks::STONE); // solid block above must remain intact!
        world::set_block(w, 13, 4, 12, ladder_id);
        world::set_block(w, 12, 4, 12, blocks::AIR);
        var side_popped: crack::PoppedBlock[>..] = [];
        let sp = crack::cascade_support_break_collect(w, 12, 4, 12, side_popped);
        assert(sp == 1 && side_popped.len == 1 && side_popped[0].x == 13 && side_popped[0].y == 4 && side_popped[0].z == 12);
        assert(world::get_block(w, 12, 5, 12) == blocks::STONE);
        assert(world::get_block(w, 13, 4, 12) == blocks::AIR);
    }

    // Support cascade: 3-tall sugar cane column cascades all 3 blocks
    world::set_block(w, 14, 4, 14, blocks::SAND);
    world::set_block(w, 14, 5, 14, blocks::SUGAR_CANE);
    world::set_block(w, 14, 6, 14, blocks::SUGAR_CANE);
    world::set_block(w, 14, 7, 14, blocks::SUGAR_CANE);
    world::set_block(w, 14, 4, 14, blocks::AIR);
    var cane_popped: crack::PoppedBlock[>..] = [];
    let cp = crack::cascade_support_break_collect(w, 14, 4, 14, cane_popped);
    assert(cp == 3 && cane_popped.len == 3 && world::get_block(w, 14, 7, 14) == blocks::AIR);

    // Support cascade: trapdoor must NOT pop when block below breaks
    let trapdoor_id = blocks::id_by_name("minecraft:oak_trapdoor");
    if trapdoor_id != blocks::AIR {
        world::set_block(w, 16, 4, 16, blocks::STONE);
        world::set_block(w, 16, 5, 16, trapdoor_id);
        world::set_block(w, 16, 4, 16, blocks::AIR);
        var td_popped: crack::PoppedBlock[>..] = [];
        let tp = crack::cascade_support_break_collect(w, 16, 4, 16, td_popped);
        assert(tp == 0 && world::get_block(w, 16, 5, 16) == trapdoor_id);
    }

    // Support cascade: breaking lower half of a door pops upper half without double-drop
    let door_lo = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let door_hi = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    if door_lo >= 0 && door_hi >= 0 {
        world::set_block(w, 18, 4, 18, blocks::STONE);
        world::set_block(w, 18, 5, 18, door_lo as u16);
        world::set_block(w, 18, 6, 18, door_hi as u16);
        world::set_block(w, 18, 5, 18, blocks::AIR);
        var door_popped: crack::PoppedBlock[>..] = [];
        let dp = crack::cascade_support_break_collect(w, 18, 5, 18, door_popped);
        assert(dp == 1 && !door_popped[0].drop_loot && world::get_block(w, 18, 6, 18) == blocks::AIR);
    }

    // Support cascade: wall-mounted button pops when its specific backing wall breaks (even if opposite wall is solid)
    let wall_btn = blocks::id_by_state_str("minecraft:stone_button[face=wall,facing=east,powered=false]");
    if wall_btn >= 0 {
        world::set_block(w, 20, 5, 20, blocks::STONE); // backing wall behind facing=east
        world::set_block(w, 22, 5, 20, blocks::STONE); // unrelated opposite wall
        world::set_block(w, 21, 5, 20, wall_btn as u16);
        world::set_block(w, 20, 5, 20, blocks::AIR);
        var btn_popped: crack::PoppedBlock[>..] = [];
        let bp = crack::cascade_support_break_collect(w, 20, 5, 20, btn_popped);
        assert(bp == 1 && btn_popped[0].x == 21 && btn_popped[0].y == 5 && btn_popped[0].z == 20);
        assert(world::get_block(w, 21, 5, 20) == blocks::AIR);
    }

    // Support cascade: hanging lantern pops when ceiling breaks
    let hang_lantern = blocks::id_by_state_str("minecraft:lantern[hanging=true,waterlogged=false]");
    if hang_lantern >= 0 {
        world::set_block(w, 24, 6, 24, blocks::STONE);
        world::set_block(w, 24, 5, 24, hang_lantern as u16);
        world::set_block(w, 24, 6, 24, blocks::AIR);
        var lan_popped: crack::PoppedBlock[>..] = [];
        let lp = crack::cascade_support_break_collect(w, 24, 6, 24, lan_popped);
        assert(lp == 1 && world::get_block(w, 24, 5, 24) == blocks::AIR);
    }

    // CrackManager: continue_or_switch & advance_stage
    var tr = crack::Tracker {};
    assert(crack::continue_or_switch(tr, 101, 1, 4, 1, 1.0) == 0);
    let st1, chg1, fin1 = crack::advance_stage(tr, 101, 0.55);
    assert(st1 == 5 && chg1 && !fin1);
    let st2, _, fin2 = crack::advance_stage(tr, 101, 0.5);
    assert(st2 == 9 && fin2);
    for _ in 40 { crack::tick(tr); }
    assert(tr.entries[0].stage == -1);
}

fn test_mobspawn_director() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal" }, 55);
    // Preload 9x9 chunks around origin so loaded-chunk-only mobspawn finds valid ground in 24..64 ring
    var cz: i32 = -4;
    while cz <= 4 {
        var cx: i32 = -4;
        while cx <= 4 {
            let _ = world::ensure_chunk(w, cx, cz);
            cx++;
        }
        cz++;
    }
    w.daytime = 15000; // night
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, -60.0, 0.0, 0);
    var mstore = mob::Store {};
    var r = rng { 19 };
    var spawned: i32 = 0;
    for _ in 4 {
        spawned += mobspawn::spawn_tick(w, pmgr, mstore, r, false);
    }
    assert(spawned > 0 && mob::alive_count(mstore) == spawned);
    // Dry-land Overworld spawns must never pick aquatic Drowned
    for m in mstore.mobs {
        if m.alive {
            assert(m.species != mob::MOB_DROWNED);
        }
    }

    // Bedrock mode in broad daylight (daytime = 6000) must NOT spawn hostiles on open surface
    w.daytime = 6000;
    var be_mstore = mob::Store {};
    var r2 = rng { 77 };
    for _ in 8 {
        let _ = mobspawn::spawn_tick(w, pmgr, be_mstore, r2, true);
    }
    for m in be_mstore.mobs {
        if m.alive {
            assert(!mob::mob_entity_def(m).hostile);
        }
    }
}

fn test_lwr2_region_and_anvil_roundtrip() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, -3, -2); // negative chunk coords!
    chunk::set_block(c, 5, 4, 5, blocks::DIAMOND_ORE);
    chunk::set_biome_3d(c, 5, 64, 5, terrain::BIOME_DESERT);

    var encoded: u8[>..] = [];
    persistence::encode_chunk_lwr2(c, encoded);
    assert(encoded.len > 10 && encoded[0] == 0x78); // zlib-compressed Chunk v6 blob

    var decoded = chunk::Chunk {};
    assert(persistence::decode_chunk_lwr2_at(encoded, -3, -2, decoded));
    assert(decoded.cx == -3 && decoded.cz == -2);
    assert(chunk::get_block(decoded, 5, 4, 5) == blocks::DIAMOND_ORE);
    assert(chunk::get_biome_3d(decoded, 5, 64, 5) == terrain::BIOME_DESERT);

    // Chunk v6 vs v5 format verification: uniform (mode 0), paletted (mode 1), direct (mode 2),
    // uniform/mixed biomes, size reduction vs v5, and backward-compatible v5 decoding.
    var v6_src = chunk::Chunk {};
    v6_src.cx = 7;
    v6_src.cz = -4;
    chunk::clear_blocks(v6_src);
    chunk::fill_biomes(v6_src, terrain::BIOME_PLAINS);
    // Section 0 (Y=-64..-49): uniform non-air section (mode 0 -> 3 bytes)
    chunk::set_section_uniform_block(v6_src, 0, blocks::STONE);
    // Section 1 (Y=-48..-33): paletted section (mode 1, 3 unique blocks)
    chunk::set_block(v6_src, 0, -48, 0, blocks::DIRT);
    chunk::set_block(v6_src, 1, -48, 0, blocks::GRASS_BLOCK);
    chunk::set_block(v6_src, 2, -48, 0, blocks::DIAMOND_ORE);
    // Section 2 (Y=-32..-17): direct section (mode 2, > 256 unique block states)
    let sec2_base: i64 = 2 * 4096;
    for j in 300 {
        chunk::set_block_idx(v6_src, sec2_base + j, (j + 1) as u16);
    }
    // Uniform biome in section 0 (DESERT), mixed biome in section 1 (PLAINS + DESERT)
    chunk::set_section_uniform_biome(v6_src, 0, terrain::BIOME_DESERT);
    chunk::set_biome_cell(v6_src, 64 + 17, terrain::BIOME_DESERT);

    var raw_v6: u8[>..] = [];
    var raw_v5: u8[>..] = [];
    persistence::encode_chunk(v6_src, raw_v6);
    persistence::encode_chunk_v5(v6_src, raw_v5);
    assert(raw_v6.len > 5 && raw_v6[0] == persistence::CHUNK_FORMAT_VER_V6);
    assert(raw_v5.len > 5 && raw_v5[0] == persistence::CHUNK_FORMAT_VER_V5);
    // v6 must be significantly smaller than v5 (3B uniform + ~4.1KB paletted + 8.2KB direct vs 3 * 16.4KB)
    assert(raw_v6.len * 3 < raw_v5.len);

    var dec_v6 = chunk::Chunk {};
    assert(persistence::decode_chunk(raw_v6, 7, -4, dec_v6));
    assert(chunk::get_block(dec_v6, 8, -56, 8) == blocks::STONE);
    let sec0_uni, sec0_blk = chunk::is_section_uniform_block(dec_v6, 0);
    assert(sec0_uni && sec0_blk == blocks::STONE);
    assert(chunk::get_block(dec_v6, 0, -48, 0) == blocks::DIRT);
    assert(chunk::get_block(dec_v6, 1, -48, 0) == blocks::GRASS_BLOCK);
    assert(chunk::get_block(dec_v6, 2, -48, 0) == blocks::DIAMOND_ORE);
    assert(chunk::get_block(dec_v6, 3, -48, 0) == blocks::AIR);
    for j in 300 {
        assert(chunk::get_block_idx(dec_v6, sec2_base + j) == ((j + 1) as u16));
    }
    assert(chunk::get_block_idx(dec_v6, sec2_base + 300) == blocks::AIR);
    assert(chunk::get_biome_cell(dec_v6, 0) == terrain::BIOME_DESERT && chunk::get_biome_cell(dec_v6, 63) == terrain::BIOME_DESERT);
    assert(chunk::get_biome_cell(dec_v6, 64) == terrain::BIOME_PLAINS && chunk::get_biome_cell(dec_v6, 64 + 17) == terrain::BIOME_DESERT);

    // Legacy v5 backward compatibility through unified decode_chunk & decode_chunk_lwr2_at
    var dec_v5 = chunk::Chunk {};
    assert(persistence::decode_chunk(raw_v5, 7, -4, dec_v5));
    assert(chunk::get_block(dec_v5, 8, -56, 8) == blocks::STONE);
    assert(chunk::get_block(dec_v5, 2, -48, 0) == blocks::DIAMOND_ORE);
    assert(chunk::get_block_idx(dec_v5, sec2_base + 299) == 300);
    assert(chunk::get_biome_cell(dec_v5, 0) == terrain::BIOME_DESERT && chunk::get_biome_cell(dec_v5, 64 + 17) == terrain::BIOME_DESERT);
    var dec_v5_lwr = chunk::Chunk {};
    assert(persistence::decode_chunk_lwr2_at(raw_v5, 7, -4, dec_v5_lwr));
    assert(chunk::get_block(dec_v5_lwr, 8, -56, 8) == blocks::STONE);

    // Full LivingWorld on-disk LWR2 region + level.json roundtrip (<dim>/region/r.-1.-1.lwr)
    let tmp_dim = "worlds_lwr2_tmp";
    assert(persistence::save_region_chunk(tmp_dim, c));
    assert(file_exists("worlds_lwr2_tmp/region/r.-1.-1.lwr"));
    var loaded_reg = chunk::Chunk {};
    assert(persistence::load_region_chunk(tmp_dim, -3, -2, loaded_reg));
    assert(chunk::get_block(loaded_reg, 5, 4, 5) == blocks::DIAMOND_ORE);
    assert(chunk::get_biome_3d(loaded_reg, 5, 64, 5) == terrain::BIOME_DESERT);

    let lmeta = persistence::LevelMeta { seed: -6650114582550703333, daytime: 6000, raining: false, thundering: false };
    assert(persistence::save_level_meta("worlds_lwr2_tmp/level.json", lmeta));
    let lmeta2, lok = persistence::load_level_meta("worlds_lwr2_tmp/level.json");
    assert(lok && lmeta2.seed == -6650114582550703333 && lmeta2.daytime == 6000 && !lmeta2.raining && !lmeta2.thundering);
    let _ = delete_file("worlds_lwr2_tmp/level.json");
    let _ = delete_file("worlds_lwr2_tmp/region/r.-1.-1.lwr");
    let _ = delete_dir("worlds_lwr2_tmp/region");
    let _ = delete_dir(tmp_dim);

    // Anvil .mca roundtrip with negative chunk coordinates (zlib compressed)
    var mca: u8[>..] = [];
    worldconvert::encode_anvil_region_single(c, 1700000000, mca);
    assert(mca.len >= worldconvert::ANVIL_HEADER_BYTES + worldconvert::ANVIL_SECTOR_BYTES);
    var decoded_mca = chunk::Chunk {};
    assert(worldconvert::decode_anvil_chunk(mca, -3, -2, decoded_mca));
    assert(chunk::get_block(decoded_mca, 5, 4, 5) == blocks::DIAMOND_ORE);

    // Bedrock subchunk v9 roundtrip (section 4 = Y 0..15)
    var sub: u8[>..] = [];
    worldconvert::encode_bedrock_subchunk(c, 4, sub);
    var c_sub = chunk::Chunk {};
    assert(worldconvert::decode_bedrock_subchunk(sub, c_sub));
    assert(chunk::get_block(c_sub, 5, 4, 5) == blocks::DIAMOND_ORE);
}

fn test_world_ticks_events_and_eviction() {
    var w = world::World {};
    var cfg = config::WorldConfig { world_type: "superflat", persistence: false, always_day: false };
    world::init(w, cfg, 12345);

    // Safe spawn cached on superflat = (0, -60.0, 0)
    let sx, sy, sz = world::find_safe_spawn(w);
    assert(sx == 0 && sy == -60.0 && sz == 0);

    // Gravity scheduled tick (min-heap) + block_changes queue
    world::set_block(w, 4, -58, 4, blocks::SAND);
    for _ in 10 { world::tick(w); }
    assert(world::get_block(w, 4, -58, 4) == blocks::AIR);
    assert(world::get_block(w, 4, -60, 4) == blocks::SAND);
    assert(w.age == 10);

    var bcs: world::BlockChange[>..] = [];
    world::drain_block_changes(w, bcs);
    assert(bcs.len >= 3);

    // Chunk eviction removes far chunks and updates O(1) dictionary index
    let _ = world::ensure_chunk(w, 10, 10);
    assert(world::find_chunk(w, 10, 10) >= 0);
    let ev = world::evict_far_chunks(w, 0, 0, 2);
    assert(ev >= 1 && world::find_chunk(w, 10, 10) < 0);
}

fn advance_fluid_ticks(w: world::World&, n: i32) {
    for _ in n {
        world::tick(w);
        let _ = fluid::tick_scheduled(w);
    }
}

fn test_failed_chunk_writes_stay_budgeted_and_loaded() {
    let tmp = "worlds_save_budget_tmp";
    let blocked_dir = "worlds_save_budget_tmp/nether";
    let budget_ns: i64 = 1000000000;
    let _ = make_dir(tmp);
    assert(write_file_atomic(blocked_dir, "block directory creation"));
    var w = world::World {};
    let cfg = config::WorldConfig { world_type: "superflat", persistence: true, directory: "worlds_save_budget_tmp" };
    world::init(w, cfg, 505);
    let nether = world::ensure_chunk_dim(w, world::DIM_NETHER, 2, -1);
    let overworld = world::ensure_chunk(w, 3, -1);
    chunk::set_block(w.chunks[nether], 3, 5, 6, blocks::DIAMOND_ORE);
    chunk::set_block(w.chunks[overworld], 3, 5, 6, blocks::DIAMOND_ORE);

    let failed, autosave_pending = world::save_dirty_chunks_budgeted(w, 1, budget_ns);
    assert(failed == 0 && autosave_pending);
    assert(w.chunks[nether].dirty && w.chunks[overworld].dirty);
    let saved, autosave_remaining = world::save_dirty_chunks_budgeted(w, 1, budget_ns);
    assert(saved == 1 && !autosave_remaining);
    assert(w.chunks[nether].dirty && !w.chunks[overworld].dirty);

    assert(!world::unload_chunk_dim(w, world::DIM_NETHER, 2, -1));
    let retained, eviction_pending = world::evict_far_chunks_budgeted(w, 0, 0, 1, 1, budget_ns);
    assert(retained == 0 && eviction_pending && w.chunks.len == 2);
    let evicted, eviction_remaining = world::evict_far_chunks_budgeted(w, 0, 0, 1, 1, budget_ns);
    assert(evicted == 1 && !eviction_remaining && w.chunks.len == 1);
    assert(world::find_chunk_dim(w, world::DIM_NETHER, 2, -1) == nether);
    assert(w.chunks[nether].dirty && chunk::get_block(w.chunks[nether], 3, 5, 6) == blocks::DIAMOND_ORE);

    assert(delete_file(blocked_dir));
    assert(world::unload_chunk_dim(w, world::DIM_NETHER, 2, -1));
    let reloaded = world::ensure_chunk_dim(w, world::DIM_NETHER, 2, -1);
    assert(!w.chunks[reloaded].dirty && chunk::get_block(w.chunks[reloaded], 3, 5, 6) == blocks::DIAMOND_ORE);
    assert(world::unload_chunk_dim(w, world::DIM_NETHER, 2, -1));

    let _ = delete_file("worlds_save_budget_tmp/nether/region/r.0.-1.lwr");
    let _ = delete_dir("worlds_save_budget_tmp/nether/region");
    let _ = delete_dir(blocked_dir);
    let _ = delete_file("worlds_save_budget_tmp/dimensions/region/r.0.-1.lwr");
    let _ = delete_dir("worlds_save_budget_tmp/dimensions/region");
    let _ = delete_dir("worlds_save_budget_tmp/dimensions");
    let _ = delete_dir(tmp);
}

fn test_fluid_flow_mechanics() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 99);
    // Preload chunks covering test coordinates (0..80, 0..80)
    for cz in 6 {
        for cx in 6 {
            let _ = world::ensure_chunk(w, cx as i32, cz as i32);
        }
    }

    // 1. Flat horizontal water spread (levels 0..7, stops at 7 blocks)
    world::set_block(w, 8, -60, 8, blocks::WATER);
    advance_fluid_ticks(w, 50);
    assert(world::get_block(w, 8, -60, 8) == blocks::WATER);
    for d in 7 {
        let dist = (d as i32) + 1;
        assert(world::get_block(w, 8 + dist, -60, 8) == blocks::WATER + (dist as u16));
        assert(world::get_block(w, 8, -60, 8 + dist) == blocks::WATER + (dist as u16));
    }
    assert(world::get_block(w, 16, -60, 8) == blocks::AIR);
    assert(world::get_block(w, 8, -60, 16) == blocks::AIR);

    // 2. Removing the source drains all flowing water back to AIR
    world::set_block(w, 8, -60, 8, blocks::AIR);
    advance_fluid_ticks(w, 80);
    for d in 8 {
        assert(world::get_block(w, 8 + (d as i32), -60, 8) == blocks::AIR);
        assert(world::get_block(w, 8, -60, 8 + (d as i32)) == blocks::AIR);
    }

    // 3. Vertical waterfall falls straight down (level=8) without mid-air fan-out, then spreads on floor
    //    (1-block spigot walls around the top source so Vanilla source horizontal spread stays contained)
    world::set_block(w, 23, -56, 24, blocks::STONE);
    world::set_block(w, 25, -56, 24, blocks::STONE);
    world::set_block(w, 24, -56, 23, blocks::STONE);
    world::set_block(w, 24, -56, 25, blocks::STONE);
    world::set_block(w, 24, -56, 24, blocks::WATER);
    advance_fluid_ticks(w, 60);
    assert(world::get_block(w, 24, -56, 24) == blocks::WATER);
    assert(world::get_block(w, 24, -57, 24) == blocks::WATER + 8);
    assert(world::get_block(w, 24, -59, 24) == blocks::WATER + 8);
    assert(world::get_block(w, 24, -60, 24) == blocks::WATER + 8);
    assert(world::get_block(w, 25, -58, 24) == blocks::AIR);
    assert(world::get_block(w, 25, -60, 24) == blocks::WATER + 1);
    assert(world::get_block(w, 31, -60, 24) == blocks::WATER + 7);
    // Removing top source drains waterfall and floor pool completely
    world::set_block(w, 24, -56, 24, blocks::AIR);
    advance_fluid_ticks(w, 140);
    assert(world::get_block(w, 24, -57, 24) == blocks::AIR);
    assert(world::get_block(w, 24, -60, 24) == blocks::AIR);
    assert(world::get_block(w, 25, -60, 24) == blocks::AIR);

    // 4. Vanilla slope-seeking: flows preferentially toward a nearby 1-block drop-off
    world::set_block(w, 43, -61, 40, blocks::AIR);
    world::set_block(w, 40, -60, 40, blocks::WATER);
    advance_fluid_ticks(w, 30);
    assert(world::get_block(w, 41, -60, 40) == blocks::WATER + 1);
    assert(world::get_block(w, 43, -61, 40) == blocks::WATER + 8);
    assert(world::get_block(w, 39, -60, 40) == blocks::AIR);
    assert(world::get_block(w, 40, -60, 41) == blocks::AIR);

    // 5. Infinite water source formation (2 adjacent water sources over solid ground)
    world::set_block(w, 50, -60, 50, blocks::WATER);
    world::set_block(w, 52, -60, 50, blocks::WATER);
    advance_fluid_ticks(w, 20);
    assert(world::get_block(w, 51, -60, 50) == blocks::WATER);
    world::set_block(w, 50, -60, 50, blocks::AIR);
    world::set_block(w, 52, -60, 50, blocks::AIR);
    advance_fluid_ticks(w, 30);
    assert(world::get_block(w, 51, -60, 50) == blocks::WATER);

    // 6. Digging adjacent to water wakes fluid flow into the newly opened block
    world::set_block(w, 60, -60, 8, blocks::STONE);
    world::set_block(w, 62, -60, 8, blocks::STONE);
    world::set_block(w, 61, -60, 7, blocks::STONE);
    world::set_block(w, 61, -60, 9, blocks::STONE);
    world::set_block(w, 61, -60, 8, blocks::WATER);
    advance_fluid_ticks(w, 15);
    world::set_block(w, 62, -60, 8, blocks::AIR);
    advance_fluid_ticks(w, 10);
    assert(world::get_block(w, 62, -60, 8) == blocks::WATER + 1);

    // 7. Overworld lava (30-tick delay, dropoff 2 -> 3 blocks) vs Nether lava (10-tick delay, dropoff 1 -> 7 blocks)
    world::set_block(w, 68, -60, 68, blocks::LAVA);
    advance_fluid_ticks(w, 15);
    assert(world::get_block(w, 69, -60, 68) == blocks::AIR);
    advance_fluid_ticks(w, 110);
    assert(world::get_block(w, 69, -60, 68) == blocks::LAVA + 2);
    assert(world::get_block(w, 70, -60, 68) == blocks::LAVA + 4);
    assert(world::get_block(w, 71, -60, 68) == blocks::LAVA + 6);
    assert(world::get_block(w, 72, -60, 68) == blocks::AIR);

    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 0, 0);
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 1, 0);
    for nx in 16 {
        world::set_block_dim(w, world::DIM_NETHER, 4 + (nx as i32), 50, 8, blocks::STONE);
        world::set_block_dim(w, world::DIM_NETHER, 4 + (nx as i32), 51, 8, blocks::AIR);
        world::set_block_dim(w, world::DIM_NETHER, 4 + (nx as i32), 51, 7, blocks::STONE);
        world::set_block_dim(w, world::DIM_NETHER, 4 + (nx as i32), 51, 9, blocks::STONE);
    }
    world::set_block_dim(w, world::DIM_NETHER, 4, 51, 8, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 5, 51, 8, blocks::LAVA);
    advance_fluid_ticks(w, 10);
    assert(world::get_block_dim(w, world::DIM_NETHER, 6, 51, 8) == blocks::LAVA + 1);
    advance_fluid_ticks(w, 80);
    assert(world::get_block_dim(w, world::DIM_NETHER, 12, 51, 8) == blocks::LAVA + 7);

    // 8. Water + Lava mixing: obsidian, cobblestone, and stone
    world::set_block(w, 30, -60, 68, blocks::LAVA);
    world::set_block(w, 30, -59, 68, blocks::WATER);
    advance_fluid_ticks(w, 10);
    assert(world::get_block(w, 30, -60, 68) == blocks::OBSIDIAN);

    world::set_block(w, 34, -60, 68, blocks::LAVA + 2);
    world::set_block(w, 34, -59, 68, blocks::WATER);
    advance_fluid_ticks(w, 10);
    assert(world::get_block(w, 34, -60, 68) == blocks::COBBLESTONE);

    world::set_block(w, 38, -60, 68, blocks::WATER);
    world::set_block(w, 38, -59, 68, blocks::LAVA);
    advance_fluid_ticks(w, 35);
    assert(world::get_block(w, 38, -60, 68) == blocks::STONE);

    // 9. Raycast for empty bucket source scooping (hits water source, blocked by stone wall)
    world::set_block(w, 10, 4, 72, blocks::WATER);
    let rx, ry, rz, rblk, rok = fluid::raycast_source(w, 10.5, 4.5, 70.5, 0.0, 0.0, 5.0);
    assert(rok && rx == 10 && ry == 4 && rz == 72 && rblk == blocks::WATER);
    world::set_block(w, 10, 4, 71, blocks::STONE);
    let _, _, _, _, rok_blocked = fluid::raycast_source(w, 10.5, 4.5, 70.5, 0.0, 0.0, 5.0);
    assert(!rok_blocked);
}

fn test_dripleaf_and_functional_blocks() {
    interact::reset_dripleaf_state();
    interact::reset_functional_state();

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 99);

    // 1. Big Dripleaf full tilt lifecycle: none -> unstable (+10t) -> partial (+10t) -> full (+100t) -> none
    let dl_none = blocks::id_by_state_str("minecraft:big_dripleaf[facing=north,tilt=none,waterlogged=false]");
    assert(dl_none >= 0);
    world::set_block(w, 10, -60, 10, dl_none as u16);
    var evs: interact::DripleafEvent[>..] = [];
    assert(interact::step_big_dripleaf(w, 10, -60, 10, true, evs));
    assert(evs.len == 1 && evs[0].java_sound == "minecraft:block.big_dripleaf.tilt_down");
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, -60, 10)) == interact::DRIPLEAF_UNSTABLE);

    for _ in 10 { w.age++; }
    evs.clear();
    assert(interact::tick_big_dripleaf(w, evs) == 1);
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, -60, 10)) == interact::DRIPLEAF_PARTIAL);

    for _ in 10 { w.age++; }
    evs.clear();
    assert(interact::tick_big_dripleaf(w, evs) == 1);
    let full_blk = world::get_block(w, 10, -60, 10);
    assert(interact::is_big_dripleaf_full_tilt(full_blk));

    for _ in 100 { w.age++; }
    evs.clear();
    assert(interact::tick_big_dripleaf(w, evs) == 1);
    assert(evs[0].java_sound == "minecraft:block.big_dripleaf.tilt_up");
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, -60, 10)) == interact::DRIPLEAF_NONE);

    // 2. Big Dripleaf step-off while unstable resets immediately to none
    evs.clear();
    assert(interact::step_big_dripleaf(w, 10, -60, 10, true, evs));
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, -60, 10)) == interact::DRIPLEAF_UNSTABLE);
    evs.clear();
    assert(interact::step_big_dripleaf(w, 10, -60, 10, false, evs));
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, -60, 10)) == interact::DRIPLEAF_NONE);

    // 3. Big Dripleaf redstone power lock
    let rs_blk = blocks::id_by_name("minecraft:redstone_block");
    world::set_block(w, 11, -60, 10, rs_blk);
    evs.clear();
    assert(!interact::step_big_dripleaf(w, 10, -60, 10, true, evs));
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, -60, 10)) == interact::DRIPLEAF_NONE);
    world::set_block(w, 11, -60, 10, blocks::AIR);

    // 4. Note Block: increments note & resolves instrument from block underneath
    let gold_blk = blocks::id_by_name("minecraft:gold_block");
    let nb_init = blocks::id_by_state_str("minecraft:note_block[instrument=harp,note=0,powered=false]");
    assert(nb_init >= 0);
    world::set_block(w, 12, -61, 10, gold_blk);
    world::set_block(w, 12, -60, 10, nb_init as u16);
    let r_nb = interact::interact_functional_block(w, 12, -60, 10, item::ITEM_AIR, 20, false, false);
    assert(r_nb.handled && r_nb.block_changed && r_nb.java_sound == "minecraft:block.note_block.bell" && r_nb.bedrock_sound == "note.bell");
    assert(redstone::get_prop_int(world::get_block(w, 12, -60, 10), "note", 0) == 1);

    // Mob-head sounds stay at pitch 1.0 while the stored note still wraps.
    let zombie_head = blocks::id_by_state_str("minecraft:zombie_head[powered=false,rotation=0]");
    let zombie_note_24 = blocks::id_by_state_str("minecraft:note_block[instrument=zombie,note=24,powered=false]");
    let zombie_note_0 = blocks::id_by_state_str("minecraft:note_block[instrument=zombie,note=0,powered=false]");
    assert(zombie_head >= 0 && zombie_note_24 >= 0 && zombie_note_0 >= 0);
    world::set_block(w, 12, -60, 10, zombie_note_24 as u16);
    world::set_block(w, 12, -59, 10, zombie_head as u16);
    let r_zombie_note = interact::interact_functional_block(w, 12, -60, 10, item::ITEM_AIR, 20, false, false);
    assert(world::get_block(w, 12, -60, 10) == zombie_note_0 as u16);
    assert(r_zombie_note.handled && r_zombie_note.block_changed && r_zombie_note.new_state == zombie_note_0 as u16);
    assert(r_zombie_note.has_sound && r_zombie_note.sound_pitch == 1.0);
    assert(r_zombie_note.java_sound == "minecraft:block.note_block.imitate.zombie" && r_zombie_note.bedrock_sound == "mob.zombie.say");

    // 5. Cake eating & candle cake
    let cake0 = blocks::id_by_state_str("minecraft:cake[bites=0]");
    world::set_block(w, 13, -60, 10, cake0 as u16);
    let r_cake = interact::interact_functional_block(w, 13, -60, 10, item::ITEM_AIR, 10, false, false);
    assert(r_cake.handled && r_cake.add_food == 2 && redstone::get_prop_int(world::get_block(w, 13, -60, 10), "bites", 0) == 1);

    // 6. Composter fill & harvest bone_meal
    let comp0 = blocks::id_by_state_str("minecraft:composter[level=0]");
    world::set_block(w, 14, -60, 10, comp0 as u16);
    let seeds = item::id_by_name("minecraft:wheat_seeds");
    let r_comp = interact::interact_functional_block(w, 14, -60, 10, seeds, 20, false, false);
    assert(r_comp.handled && r_comp.consume_held && redstone::get_prop_int(world::get_block(w, 14, -60, 10), "level", 0) == 1);
    let comp8 = blocks::id_by_state_str("minecraft:composter[level=8]");
    world::set_block(w, 14, -60, 10, comp8 as u16);
    let r_comp_h = interact::interact_functional_block(w, 14, -60, 10, item::ITEM_AIR, 20, false, false);
    assert(r_comp_h.handled && r_comp_h.give_item_id == item::id_by_name("minecraft:bone_meal"));
    assert(redstone::get_prop_int(world::get_block(w, 14, -60, 10), "level", 8) == 0);

    // 7. Cauldron fill & empty
    let cauld = blocks::id_by_name("minecraft:cauldron");
    world::set_block(w, 15, -60, 10, cauld);
    let r_cf = interact::interact_functional_block(w, 15, -60, 10, item::id_by_name("minecraft:water_bucket"), 20, false, false);
    assert(r_cf.handled && r_cf.replace_held_id == item::id_by_name("minecraft:bucket"));
    assert(redstone::get_prop_int(world::get_block(w, 15, -60, 10), "level", 0) == 3);
    let r_cb = interact::interact_functional_block(w, 15, -60, 10, item::id_by_name("minecraft:glass_bottle"), 20, false, false);
    assert(r_cb.handled && r_cb.replace_held_id == item::id_by_name("minecraft:potion"));
    assert(redstone::get_prop_int(world::get_block(w, 15, -60, 10), "level", 0) == 2);

    // 8. Campfire extinguish & relight
    let cf_lit = blocks::id_by_state_str("minecraft:campfire[facing=north,lit=true,signal_fire=false,waterlogged=false]");
    world::set_block(w, 16, -60, 10, cf_lit as u16);
    let r_ext = interact::interact_functional_block(w, 16, -60, 10, item::ITEM_IRON_SHOVEL, 20, false, false);
    assert(r_ext.handled && !redstone::get_prop_bool(world::get_block(w, 16, -60, 10), "lit"));
    let r_ign = interact::interact_functional_block(w, 16, -60, 10, item::id_by_name("minecraft:flint_and_steel"), 20, false, false);
    assert(r_ign.handled && redstone::get_prop_bool(world::get_block(w, 16, -60, 10), "lit"));

    // 9. Respawn Anchor charge, Overworld explosion (vanilla power 5.0), and Nether set spawn
    let ra0 = blocks::id_by_state_str("minecraft:respawn_anchor[charges=0]");
    world::set_block(w, 17, -60, 10, ra0 as u16);
    let r_ra1 = interact::interact_functional_block(w, 17, -60, 10, item::id_by_name("minecraft:glowstone"), 20, false, false);
    assert(r_ra1.handled && r_ra1.consume_held && redstone::get_prop_int(world::get_block(w, 17, -60, 10), "charges", 0) == 1);
    let r_ra2 = interact::interact_functional_block(w, 17, -60, 10, item::ITEM_AIR, 20, false, false);
    assert(r_ra2.handled && r_ra2.trigger_explosion && r_ra2.explosion_power == 5.0 && !r_ra2.set_respawn);
    assert(world::get_block(w, 17, -60, 10) == blocks::AIR);
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 1, 0);
    world::set_block_dim(w, world::DIM_NETHER, 17, 64, 10, ra0 as u16);
    let r_ran1 = interact::interact_functional_block_dim(w, world::DIM_NETHER, 17, 64, 10, item::id_by_name("minecraft:glowstone"), 20, false, false);
    assert(r_ran1.handled && r_ran1.consume_held && redstone::get_prop_int(world::get_block_dim(w, world::DIM_NETHER, 17, 64, 10), "charges", 0) == 1);
    let r_ran2 = interact::interact_functional_block_dim(w, world::DIM_NETHER, 17, 64, 10, item::ITEM_AIR, 20, false, false);
    assert(r_ran2.handled && r_ran2.set_respawn && !r_ran2.trigger_explosion);

    // 10. Jukebox insert & eject
    let jb0 = blocks::id_by_state_str("minecraft:jukebox[has_record=false]");
    world::set_block(w, 18, -60, 10, jb0 as u16);
    let disc13 = item::id_by_name("minecraft:music_disc_13");
    let r_jb1 = interact::interact_functional_block(w, 18, -60, 10, disc13, 20, false, false);
    assert(r_jb1.handled && r_jb1.consume_held && redstone::get_prop_bool(world::get_block(w, 18, -60, 10), "has_record"));
    let r_jb2 = interact::interact_functional_block(w, 18, -60, 10, item::ITEM_AIR, 20, false, false);
    assert(r_jb2.handled && r_jb2.give_item_id == disc13 && !redstone::get_prop_bool(world::get_block(w, 18, -60, 10), "has_record"));

    // 11. Dragon Egg teleport, Flower Pot, End Portal Frame, Sweet Berry Bush, Beehive, Tool interactions, Workstations
    world::set_block(w, 19, -60, 10, blocks::DRAGON_EGG);
    let r_egg = interact::interact_functional_block(w, 19, -60, 10, item::ITEM_AIR, 20, false, false);
    assert(r_egg.handled && r_egg.has_second_block && world::get_block(w, 19, -60, 10) == blocks::AIR);
    assert(world::get_block(w, r_egg.second_x, r_egg.second_y, r_egg.second_z) == blocks::DRAGON_EGG);

    world::set_block(w, 20, -60, 10, blocks::id_by_name("minecraft:flower_pot"));
    let r_pot1 = interact::interact_functional_block(w, 20, -60, 10, item::id_by_name("minecraft:poppy"), 20, false, false);
    assert(r_pot1.handled && r_pot1.consume_held && world::get_block(w, 20, -60, 10) == blocks::id_by_name("minecraft:potted_poppy"));
    let r_pot2 = interact::interact_functional_block(w, 20, -60, 10, item::ITEM_AIR, 20, false, false);
    assert(r_pot2.handled && r_pot2.give_item_id == item::id_by_name("minecraft:poppy"));

    world::set_block(w, 21, -60, 10, blocks::OAK_LOG);
    let r_strip = interact::interact_functional_block(w, 21, -60, 10, item::ITEM_IRON_AXE, 20, false, false);
    assert(r_strip.handled && r_strip.block_changed);

    let w_jt, w_bt, _, w_ok = interact::workstation_menu_info("minecraft:anvil");
    assert(w_ok && w_jt == 8 && w_bt == 5);
}

fn test_steelmc_ffi_hardening_and_fallback() {
    terrain::steel_reset_health_state();

    // 1. Timeout bounds check
    let t_ns = terrain::steel_timeout_ns();
    assert(t_ns >= terrain::STEEL_MIN_TIMEOUT_NS && t_ns <= terrain::STEEL_MAX_TIMEOUT_NS);

    // 2. Circuit breaker transitions: closed -> 2 failures (still closed) -> 3rd failure (open 30s)
    let base_ns: i64 = 1000000000000;
    assert(!terrain::steel_circuit_is_open_at(base_ns));
    terrain::steel_record_failure_at(base_ns, false);
    assert(!terrain::steel_circuit_is_open_at(base_ns + 1));
    assert(terrain::steel_circuit_trip_count() == 0);
    terrain::steel_record_failure_at(base_ns + 10, false);
    assert(!terrain::steel_circuit_is_open_at(base_ns + 11));
    assert(terrain::steel_circuit_trip_count() == 0);
    terrain::steel_record_failure_at(base_ns + 20, false);
    assert(terrain::steel_circuit_trip_count() == 1);
    assert(terrain::steel_failure_count() == 3);
    assert(terrain::steel_timeout_count() == 0);
    assert(terrain::steel_circuit_is_open_at(base_ns + 20 + terrain::STEEL_COOLDOWN_NS - 1));
    assert(!terrain::steel_circuit_is_open_at(base_ns + 20 + terrain::STEEL_COOLDOWN_NS));

    // 3. Hard timeout immediately trips circuit with exponential backoff (60s -> 120s -> 240s -> 300s)
    let t_half = base_ns + 20 + terrain::STEEL_COOLDOWN_NS;
    terrain::steel_record_failure_at(t_half, true);
    assert(terrain::steel_circuit_trip_count() == 2);
    assert(terrain::steel_timeout_count() == 1);
    assert(terrain::steel_circuit_is_open_at(t_half + terrain::STEEL_COOLDOWN_NS * 2 - 1));
    assert(!terrain::steel_circuit_is_open_at(t_half + terrain::STEEL_COOLDOWN_NS * 2));
    assert(terrain::steel_cooldown_for_trip(1) == terrain::STEEL_COOLDOWN_NS);
    assert(terrain::steel_cooldown_for_trip(2) == terrain::STEEL_COOLDOWN_NS * 2);
    assert(terrain::steel_cooldown_for_trip(3) == terrain::STEEL_COOLDOWN_NS * 4);
    assert(terrain::steel_cooldown_for_trip(4) == terrain::STEEL_COOLDOWN_NS * 8);
    assert(terrain::steel_cooldown_for_trip(5) == terrain::STEEL_MAX_COOLDOWN_NS);

    // 4. Success resets failure streak, trip count, and open deadline
    terrain::steel_record_success();
    assert(!terrain::steel_circuit_is_open_at(t_half + 1));
    assert(terrain::steel_circuit_trip_count() == 0);

    // 5. Decoded buffer validator: rejects partial/short, all-air floor, invalid biome, invalid block state
    var short_blks: u16[16] = [blocks::BEDROCK; 16];
    var short_bio:  u8[16]  = [terrain::BIOME_PLAINS; 16];
    assert(!terrain::steel_validate_decoded_chunk(short_blks, short_bio));

    var val_blks: u16[98304] = [0; 98304];
    var val_bio:  u8[1536]   = [terrain::BIOME_PLAINS; 1536];
    assert(!terrain::steel_validate_decoded_chunk(val_blks, val_bio));
    val_blks[0] = blocks::BEDROCK;
    assert(terrain::steel_validate_decoded_chunk(val_blks, val_bio));
    val_bio[500] = 67;
    assert(!terrain::steel_validate_decoded_chunk(val_blks, val_bio));
    val_bio[500] = terrain::BIOME_PLAINS;
    val_blks[1000] = terrain::STEEL_BLOCK_STATE_LIMIT;
    assert(!terrain::steel_validate_decoded_chunk(val_blks, val_bio));
    val_blks[1000] = blocks::STONE;
    assert(terrain::steel_validate_decoded_chunk(val_blks, val_bio));

    // 6. C FFI undersized-slice & null-handle guards: return false and zero buffers without crashing
    assert(!blocks::steel_generate_chunk(0, 0, short_blks, short_bio));
    assert(short_blks[0] == 0 && short_bio[0] == 0);
    short_blks[0] = blocks::BEDROCK;
    short_bio[0] = terrain::BIOME_PLAINS;
    assert(!blocks::steel_ctx_generate_chunk(0, 0, 0, short_blks, short_bio));
    assert(short_blks[0] == 0 && short_bio[0] == 0);

    // 7. Open circuit forces deterministic pure-Goose fallback identical to generate_overworld_fallback
    //    for both global `generate_overworld` and per-worker `generate_overworld_with_ctx`.
    let b_before = chunk::pool_active_block_sections();
    let bio_before = chunk::pool_active_biome_sections();
    terrain::steel_reset_health_state();
    terrain::steel_record_failure_at(clock_ns(), true);
    assert(terrain::steel_circuit_is_open());
    assert(terrain::worldgen_backend_name() == "pure-goose-fallback");

    var c_open = chunk::Chunk {};
    var c_ctx = chunk::Chunk {};
    var c_ref = chunk::Chunk {};
    terrain::generate_overworld(c_open, 123456, 3, -2);
    assert(!terrain::generate_overworld_with_ctx(c_ctx, 1, 123456, 3, -2));
    terrain::generate_overworld_fallback(c_ref, 123456, 3, -2);
    assert(c_open.generated && c_ctx.generated && c_ref.generated);
    assert(terrain::steel_fallback_count() >= 2);
    for i in 256 {
        assert(c_open.heightmap[i] == c_ref.heightmap[i]);
        assert(c_open.motion_blocking[i] == c_ref.motion_blocking[i]);
        assert(c_ctx.heightmap[i] == c_ref.heightmap[i]);
        assert(c_ctx.motion_blocking[i] == c_ref.motion_blocking[i]);
    }
    for i in chunk::BIOME_COUNT {
        assert(chunk::get_biome_cell(c_open, i) == chunk::get_biome_cell(c_ref, i));
        assert(chunk::get_biome_cell(c_ctx, i) == chunk::get_biome_cell(c_ref, i));
    }
    for ly in 16 {
        assert(chunk::get_block(c_open, 5, -64 + (ly as i32), 9) == chunk::get_block(c_ref, 5, -64 + (ly as i32), 9));
        assert(chunk::get_block(c_ctx, 5, -64 + (ly as i32), 9) == chunk::get_block(c_ref, 5, -64 + (ly as i32), 9));
    }
    chunk::release_sections(c_open);
    chunk::release_sections(c_ctx);
    chunk::release_sections(c_ref);
    assert(chunk::pool_active_block_sections() == b_before);
    assert(chunk::pool_active_biome_sections() == bio_before);

    // Restore clean health state for subsequent tests
    terrain::steel_reset_health_state();
}

fn test_paletted_section_compaction() {
    let b4_0 = chunk::pool_active_block4_sections();
    let b8_0 = chunk::pool_active_block8_sections();
    let b16_0 = chunk::pool_active_block16_sections();
    let sky_0 = chunk::pool_active_sky_sections();
    let blk_0 = chunk::pool_active_blk_sections();
    let bio_0 = chunk::pool_active_biome_sections();

    var c = chunk::Chunk {};
    assert(chunk::chunk_memory_bytes(c) == chunk::CHUNK_HEADER_BYTES);
    assert(chunk::section_block_tier(c, 0) == -1);
    assert(chunk::non_air_count(c) == 0);
    assert(c.non_empty_mask == 0);

    // 1. Uniform -> Tier4 (<= 16 unique states)
    for i in 15 {
        chunk::set_block_idx(c, i, (i + 1) as u16);
    }
    assert(chunk::section_block_tier(c, 0) == chunk::BLOCK_TIER_4);
    assert(chunk::pool_active_block4_sections() == b4_0 + 1);
    assert(chunk::section_non_air(c, 0) == 15);
    assert((c.non_empty_mask & 1) == 1);
    for i in 15 {
        assert(chunk::get_block_idx(c, i) == ((i + 1) as u16));
    }
    assert(chunk::get_block_idx(c, 15) == blocks::AIR);

    // 2. Tier4 -> Tier8 promotion (17th unique state)
    chunk::set_block_idx(c, 15, 16);
    assert(chunk::section_block_tier(c, 0) == chunk::BLOCK_TIER_8);
    assert(chunk::pool_active_block4_sections() == b4_0);
    assert(chunk::pool_active_block8_sections() == b8_0 + 1);
    for i in 16 {
        assert(chunk::get_block_idx(c, i) == ((i + 1) as u16));
    }

    // 3. Tier8 -> Tier16 promotion (> 256 unique states)
    for i in 16..270 {
        chunk::set_block_idx(c, i, (i + 1) as u16);
    }
    assert(chunk::section_block_tier(c, 0) == chunk::BLOCK_TIER_16);
    assert(chunk::pool_active_block8_sections() == b8_0);
    assert(chunk::pool_active_block16_sections() == b16_0 + 1);
    assert(chunk::section_non_air(c, 0) == 270);
    for i in 270 {
        assert(chunk::get_block_idx(c, i) == ((i + 1) as u16));
    }

    // 4. Demotion Tier16 -> Tier8 -> Tier4 -> Uniform via compact_block_sections
    for i in 20..270 {
        chunk::set_block_idx(c, i, blocks::AIR);
    }
    chunk::compact_block_sections(c);
    assert(chunk::section_block_tier(c, 0) == chunk::BLOCK_TIER_8);
    assert(chunk::pool_active_block16_sections() == b16_0);
    assert(chunk::pool_active_block8_sections() == b8_0 + 1);
    assert(chunk::section_non_air(c, 0) == 20);

    for i in 5..20 {
        chunk::set_block_idx(c, i, blocks::AIR);
    }
    chunk::compact_block_sections(c);
    assert(chunk::section_block_tier(c, 0) == chunk::BLOCK_TIER_4);
    assert(chunk::pool_active_block8_sections() == b8_0);
    assert(chunk::pool_active_block4_sections() == b4_0 + 1);
    assert(chunk::section_non_air(c, 0) == 5);

    for i in 5 {
        chunk::set_block_idx(c, i, blocks::AIR);
    }
    chunk::compact_block_sections(c);
    assert(chunk::section_block_tier(c, 0) == -1);
    assert(chunk::pool_active_block4_sections() == b4_0);
    assert(chunk::section_non_air(c, 0) == 0);
    assert(c.non_empty_mask == 0);

    // 5. Fluid counter tracking
    chunk::set_block(c, 2, -64, 2, blocks::WATER);
    assert(chunk::section_fluid_count(c, 0) == 1);
    chunk::set_block(c, 2, -64, 2, blocks::AIR);
    assert(chunk::section_fluid_count(c, 0) == 0);

    // 6. Split 4-bit sky/block light pools (even & odd nibble offsets + independent compaction)
    assert(!chunk::section_has_block_light(c, 4));
    chunk::set_sky_light_idx(c, 4 * 4096 + 0, 7);
    chunk::set_sky_light_idx(c, 4 * 4096 + 1, 11);
    assert(chunk::pool_active_sky_sections() == sky_0 + 1);
    assert(chunk::pool_active_blk_sections() == blk_0);
    assert(!chunk::section_has_block_light(c, 4));
    assert(chunk::get_sky_light_idx(c, 4 * 4096 + 0) == 7);
    assert(chunk::get_sky_light_idx(c, 4 * 4096 + 1) == 11);
    assert(chunk::get_sky_light_idx(c, 4 * 4096 + 2) == 15);
    assert(chunk::get_block_light_idx(c, 4 * 4096 + 0) == 0);

    chunk::set_block_light_idx(c, 4 * 4096 + 0, 14);
    chunk::set_block_light_idx(c, 4 * 4096 + 1, 9);
    assert(chunk::pool_active_blk_sections() == blk_0 + 1);
    assert(chunk::section_has_block_light(c, 4));
    assert(chunk::get_light_idx(c, 4 * 4096 + 0) == ((7 << 4) | 14));
    assert(chunk::get_light_idx(c, 4 * 4096 + 1) == ((11 << 4) | 9));

    chunk::clear_block_light(c);
    assert(chunk::pool_active_blk_sections() == blk_0);
    assert(!chunk::section_has_block_light(c, 4));
    chunk::set_section_sky_light(c, 4, 15);
    assert(chunk::pool_active_sky_sections() == sky_0);

    // 7. Pooled 64B biome sections + compaction
    chunk::set_biome_sec_cell(c, 3, 5, terrain::BIOME_DESERT);
    assert(chunk::pool_active_biome_sections() == bio_0 + 1);
    assert(chunk::get_biome_sec_cell(c, 3, 5) == terrain::BIOME_DESERT);
    assert(chunk::get_biome_sec_cell(c, 3, 6) == chunk::BIOME_PLAINS);
    chunk::set_biome_sec_cell(c, 3, 5, chunk::BIOME_PLAINS);
    chunk::compact_biome_sections(c);
    assert(chunk::pool_active_biome_sections() == bio_0);

    chunk::release_sections(c);
    assert(chunk::pool_active_block_sections() == b4_0 + b8_0 + b16_0);
    assert(chunk::pool_active_light_sections() == sky_0 + blk_0);
    assert(chunk::pool_active_biome_sections() == bio_0);

    // 8. Live generated chunk memory verification (Superflat & Overworld)
    var sf = chunk::Chunk {};
    terrain::generate_superflat(sf, 0, 0);
    light::recompute_all(sf);
    let sf_bytes = chunk::chunk_memory_bytes(sf);
    assert(sf_bytes < 10000);
    chunk::release_sections(sf);

    var ow = chunk::Chunk {};
    terrain::generate_overworld(ow, 42, 0, 0);
    light::recompute_all(ow);
    let ow_bytes = chunk::chunk_memory_bytes(ow);
    // Must be dramatically smaller than legacy ~105 KiB typical Overworld footprint
    assert(ow_bytes > 10000 && ow_bytes < 75000);
    chunk::release_sections(ow);

    assert(chunk::pool_active_block_sections() == b4_0 + b8_0 + b16_0);
    assert(chunk::pool_active_light_sections() == sky_0 + blk_0);
    assert(chunk::pool_active_biome_sections() == bio_0);
}

fn clear_column(w: world::World&, x: i32, z: i32) {
    var y = chunk::MIN_Y;
    while y <= chunk::MAX_Y {
        world::set_block(w, x, y, z, blocks::AIR);
        y++;
    }
}

fn fill_column(w: world::World&, x: i32, z: i32, y_lo: i32, y_hi: i32, state: u16) {
    var y = y_lo;
    while y <= y_hi {
        world::set_block(w, x, y, z, state);
        y++;
    }
}

fn test_safe_spawn_y_resolution() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 4242);
    let _ = world::ensure_chunk(w, 0, 0);

    // 1. Void column: all AIR from -64..319 must never return a safe spawn Y;
    //    safe_respawn_y must clamp out-of-bounds fallbacks into [-63.0, 318.0].
    clear_column(w, 1, 1);
    let _, ok_void = world::resolve_safe_spawn_y(w, 1, 1);
    assert(!ok_void);
    assert(world::safe_respawn_y(w, 1, 1, -100.0) == -63.0);
    assert(world::safe_respawn_y(w, 1, 1, 400.0) == 318.0);
    assert(world::safe_respawn_y(w, 1, 1, 64.0) == 64.0);

    // 2. Solid pillar from -64..319: must reject (never spawn at Y=320 out of bounds or suffocate).
    fill_column(w, 2, 1, chunk::MIN_Y, chunk::MAX_Y, blocks::STONE);
    let _, ok_pillar = world::resolve_safe_spawn_y(w, 2, 1);
    assert(!ok_pillar);

    // 3. Heightmap bounds:
    //    (a) Lower bound: solid bedrock at Y=-64 with 2 air blocks (-63, -62) -> Y=-63.0.
    clear_column(w, 3, 1);
    world::set_block(w, 3, chunk::MIN_Y, 1, blocks::BEDROCK);
    let y_lo, ok_lo = world::resolve_safe_spawn_y(w, 3, 1);
    assert(ok_lo && y_lo == -63.0);

    //    (b) Upper bound valid: solid stone up to Y=317, air at 318..319 -> Y=318.0.
    fill_column(w, 4, 1, chunk::MIN_Y, chunk::MAX_Y - 2, blocks::STONE);
    world::set_block(w, 4, chunk::MAX_Y - 1, 1, blocks::AIR);
    world::set_block(w, 4, chunk::MAX_Y, 1, blocks::AIR);
    let y_hi, ok_hi = world::resolve_safe_spawn_y(w, 4, 1);
    assert(ok_hi && y_hi == 318.0);
    // Bedrock eye height at upper bound stays within world head block Y=319.
    let eye_hi = world::spawn_feet_to_eye_y(y_hi);
    assert(floor(eye_hi) as i32 == chunk::MAX_Y);

    //    (c) Upper bound overflow: solid stone up to Y=318, air only at 319 -> rejected.
    fill_column(w, 5, 1, chunk::MIN_Y, chunk::MAX_Y - 1, blocks::STONE);
    world::set_block(w, 5, chunk::MAX_Y, 1, blocks::AIR);
    let _, ok_over = world::resolve_safe_spawn_y(w, 5, 1);
    assert(!ok_over);

    // 4. Water, lava, and hazardous surfaces/clearance (isolated columns so water/lava never react):
    //    (a) Open water column -> rejected.
    clear_column(w, 1, 5);
    fill_column(w, 1, 5, chunk::MIN_Y, 50, blocks::STONE);
    fill_column(w, 1, 5, 51, 62, blocks::WATER);
    let _, ok_water = world::resolve_safe_spawn_y(w, 1, 5);
    assert(!ok_water);

    //    (b) Lava pool on solid ground -> rejected.
    clear_column(w, 4, 5);
    fill_column(w, 4, 5, chunk::MIN_Y, 60, blocks::STONE);
    world::set_block(w, 4, 61, 5, blocks::LAVA);
    let _, ok_lava = world::resolve_safe_spawn_y(w, 4, 5);
    assert(!ok_lava);

    //    (c) Lava at head height (ground=60, feet=61 AIR, head=62 LAVA) -> rejected.
    clear_column(w, 7, 5);
    fill_column(w, 7, 5, chunk::MIN_Y, 60, blocks::STONE);
    world::set_block(w, 7, 62, 5, blocks::LAVA);
    let _, ok_head_lava = world::resolve_safe_spawn_y(w, 7, 5);
    assert(!ok_head_lava);

    //    (d) Magma block, ice, cactus surfaces -> rejected.
    clear_column(w, 10, 5);
    fill_column(w, 10, 5, chunk::MIN_Y, 59, blocks::STONE);
    world::set_block(w, 10, 60, 5, blocks::MAGMA_BLOCK);
    let _, ok_magma = world::resolve_safe_spawn_y(w, 10, 5);
    assert(!ok_magma);
    world::set_block(w, 10, 60, 5, blocks::ICE);
    let _, ok_ice = world::resolve_safe_spawn_y(w, 10, 5);
    assert(!ok_ice);
    world::set_block(w, 10, 60, 5, blocks::CACTUS);
    let _, ok_cactus = world::resolve_safe_spawn_y(w, 10, 5);
    assert(!ok_cactus);

    //    (e) Fire at feet height -> rejected.
    clear_column(w, 13, 5);
    fill_column(w, 13, 5, chunk::MIN_Y, 60, blocks::STONE);
    let fire_id = blocks::id_by_name("minecraft:fire");
    world::set_block(w, 13, 61, 5, fire_id);
    let _, ok_fire = world::resolve_safe_spawn_y(w, 13, 5);
    assert(!ok_fire);

    //    (f) Passable non-solid foliage (short grass) at feet height on grass block -> accepted.
    clear_column(w, 1, 9);
    world::set_block(w, 1, 60, 9, blocks::GRASS_BLOCK);
    world::set_block(w, 1, 61, 9, blocks::SHORT_GRASS);
    let y_grass, ok_grass = world::resolve_safe_spawn_y(w, 1, 9);
    assert(ok_grass && y_grass == 61.0);

    // 5. Roofed cavern (suffocation prevention):
    //    Solid column up to MAX_Y=319 with a 1-block pocket at Y=100 (must skip)
    //    and a 2-block-tall cavern at Y=65..66 above stone floor Y=64 -> resolves to Y=65.0.
    fill_column(w, 4, 9, chunk::MIN_Y, chunk::MAX_Y, blocks::STONE);
    world::set_block(w, 4, 100, 9, blocks::AIR);
    world::set_block(w, 4, 65, 9, blocks::AIR);
    world::set_block(w, 4, 66, 9, blocks::AIR);
    let y_cav, ok_cav = world::resolve_safe_spawn_y(w, 4, 9);
    assert(ok_cav && y_cav == 65.0);
    assert(world::safe_respawn_y(w, 4, 9, 120.0) == 65.0);

    //    Roofed cavern with lava sitting on top of the roof (Y=91) -> skips lava roof, lands at Y=51.0.
    clear_column(w, 7, 9);
    fill_column(w, 7, 9, chunk::MIN_Y, 50, blocks::STONE);
    fill_column(w, 7, 9, 53, 90, blocks::STONE);
    world::set_block(w, 7, 91, 9, blocks::LAVA);
    let y_lcav, ok_lcav = world::resolve_safe_spawn_y(w, 7, 9);
    assert(ok_lcav && y_lcav == 51.0);

    // 6. Bedrock eye-height / Java feet-offset roundtrip consistency.
    let samples: f64[4] = [-63.0, -60.0, 64.0, 318.0];
    for i in 4 {
        let fy = samples[i];
        let ey = world::spawn_feet_to_eye_y(fy);
        let back = world::spawn_eye_to_feet_y(ey);
        let diff = if back >= fy { back - fy } else { fy - back };
        assert(diff < 0.000001);
        assert((floor(ey) as i32) == (floor(fy) as i32) + 1);
    }

    // 7. Determinism & safety invariants on Overworld find_safe_spawn.
    var ow1 = world::World {};
    var ow2 = world::World {};
    let ow_cfg = config::WorldConfig { world_type: "normal", persistence: false };
    world::init(ow1, ow_cfg, 777777);
    world::init(ow2, ow_cfg, 777777);
    let sx1, sy1, sz1 = world::find_safe_spawn(ow1);
    let sx2, sy2, sz2 = world::find_safe_spawn(ow2);
    assert(sx1 == sx2 && sy1 == sy2 && sz1 == sz2);
    assert(sy1 >= world::SPAWN_MIN_FEET_Y && sy1 <= world::SPAWN_MAX_FEET_Y);
    let gy = (floor(sy1) as i32) - 1;
    assert(world::is_safe_spawn_standing_spot_dim(ow1, world::DIM_OVERWORLD, sx1, gy, sz1));
}

fn tw_read_codec_bitset_u32(buf: const u8[:], at: i64) -> u32, i64, bool {
    let nbytes, vn, ok = codec::read_i32(buf, at);
    if !ok || nbytes < 0 || nbytes > 4 { return 0, 0, false; }
    let start = at + vn;
    let end = start + nbytes;
    if end > buf.len { return 0, 0, false; }
    var bits: u32 = 0;
    var bi:   i32 = 0;
    while bi < nbytes {
        let b: u32 = buf[start + bi];
        bits = bits | (b << ((bi * 8) as u32));
        bi++;
    }
    return bits, vn + nbytes, true;
}

fn tw_popcount_u32_26(mask: u32) -> i32 {
    var cnt:   i32 = 0;
    var bit_i: u32 = 0;
    while bit_i < 26 {
        if (mask & ((1 as u32) << bit_i)) != 0 { cnt++; }
        bit_i++;
    }
    return cnt;
}

fn tw_skip_chunk_prefix(pkt: const u8[:]) -> i64, i64 {
    let plen, n0, ok0 = codec::read_i32(pkt, 0);
    assert(ok0 && plen > 0 && n0 + plen == pkt.len);
    let body_start = n0;
    let body_end = n0 + plen;
    let pid, n1, ok1 = codec::read_i32(pkt, body_start);
    assert(ok1 && pid == java_packets::CB_PLAY_CHUNK_DATA);
    var off: i64 = body_start + n1 + 8; // skip cx, cz
    let hm_cnt, n_hm, ok_hm = codec::read_i32(pkt, off);
    assert(ok_hm && hm_cnt == 2);
    off += n_hm;
    for _ in 2 {
        let _, n_ht, ok_ht = codec::read_i32(pkt, off);
        assert(ok_ht);
        off += n_ht;
        let hm_longs, n_hl, ok_hl = codec::read_i32(pkt, off);
        assert(ok_hl && hm_longs == 37);
        off += n_hl + 37 * 8;
    }
    let sec_len, n_sl, ok_sl = codec::read_i32(pkt, off);
    assert(ok_sl && sec_len > 0 && off + n_sl + sec_len <= body_end);
    off += n_sl + sec_len;
    let be_cnt, n_be, ok_be = codec::read_i32(pkt, off);
    assert(ok_be && be_cnt >= 0);
    off += n_be;
    for _ in be_cnt {
        off += 3;
        let _, n_bet, ok_bet = codec::read_i32(pkt, off);
        assert(ok_bet);
        off += n_bet + 2;
    }
    return off, body_end;
}

fn test_java_sparse_overworld_sky_mask() {
    let all_bits: u32 = 0x03FFFFFF;

    // 1. Overworld chunk with 5 dark underground sections (s=0..4, Y=-64..15 solid STONE),
    //    1 mixed non-uniform lit section (s=5, Y=16..31 with stone block at (4,24,4)),
    //    and 18 uniform full-sky sections (s=6..23, Y=32..319 AIR).
    var c_dark = chunk::Chunk { dim: 0, cx: 0, cz: 0 };
    chunk::clear_blocks(c_dark);
    var y: i32 = chunk::MIN_Y;
    while y <= 15 {
        for lz in 16 {
            for lx in 16 {
                chunk::set_block_idx(c_dark, chunk::block_index(lx as i32, y, lz as i32), blocks::STONE);
            }
        }
        y++;
    }
    chunk::set_block(c_dark, 4, 24, 4, blocks::STONE);
    chunk::compact_block_sections(c_dark);
    chunk::recompute_heightmap(c_dark);
    light::recompute_all(c_dark);

    for s in 5 {
        let uni, uval = chunk::is_section_uniform_sky(c_dark, s as i32);
        assert(uni && uval == 0);
    }
    let u5, _ = chunk::is_section_uniform_sky(c_dark, 5);
    assert(!u5);
    assert(chunk::get_sky_light_idx(c_dark, chunk::block_index(4, 24, 4)) == 0);
    assert(chunk::get_sky_light_idx(c_dark, chunk::block_index(4, 23, 4)) == 14);

    var pkt: u8[>..] = [];
    java_packets::encode_chunk_data_with_light(pkt, c_dark);
    let off0, body_end = tw_skip_chunk_prefix(pkt);
    var off: i64 = off0;

    let sky_mask, n_sm, ok_sm = tw_read_codec_bitset_u32(pkt, off);
    assert(ok_sm);
    off += n_sm;
    let blk_mask, n_bm, ok_bm = tw_read_codec_bitset_u32(pkt, off);
    assert(ok_bm && blk_mask == 0);
    off += n_bm;
    let empty_sky_mask, n_esm, ok_esm = tw_read_codec_bitset_u32(pkt, off);
    assert(ok_esm);
    off += n_esm;
    let empty_blk_mask, n_ebm, ok_ebm = tw_read_codec_bitset_u32(pkt, off);
    assert(ok_ebm && empty_blk_mask == all_bits);
    off += n_ebm;

    // Partition invariants: bit 0 + bits 1..5 in empty_sky_mask; bits 6..25 in sky_mask (20 < 25).
    assert((sky_mask & empty_sky_mask) == 0);
    assert((sky_mask | empty_sky_mask) == all_bits);
    assert((sky_mask ^ empty_sky_mask) == all_bits);
    assert(sky_mask == 0x03FFFFC0);
    assert(empty_sky_mask == 0x0000003F);

    let sky_cnt, n_sc, ok_sc = codec::read_i32(pkt, off);
    let pop_sky = tw_popcount_u32_26(sky_mask);
    assert(ok_sc && pop_sky == 20 && sky_cnt == pop_sky && sky_cnt < 25);
    off += n_sc;

    // Verify bit-identical nibble encoding for every lit world section + above-world 0xFF array.
    for s in chunk::SECTIONS {
        if (sky_mask & ((1 as u32) << ((s + 1) as u32))) == 0 { continue; }
        let alen, n_al, ok_al = codec::read_i32(pkt, off);
        assert(ok_al && alen == 2048 && off + n_al + alen <= body_end);
        off += n_al;
        let base_y = chunk::MIN_Y + s * 16;
        var out_i: i64 = 0;
        for dy in 16 {
            for dz in 16 {
                var dx: i32 = 0;
                while dx < 16 {
                    let lo = chunk::get_sky_light_idx(c_dark, chunk::block_index(dx, base_y + (dy as i32), dz as i32));
                    let hi = chunk::get_sky_light_idx(c_dark, chunk::block_index(dx + 1, base_y + (dy as i32), dz as i32));
                    let want: u8 = lo | (hi << 4);
                    assert(pkt[off + out_i] == want);
                    out_i++;
                    dx += 2;
                }
            }
        }
        off += alen;
    }
    let top_len, n_tl, ok_tl = codec::read_i32(pkt, off);
    assert(ok_tl && top_len == 2048 && off + n_tl + top_len <= body_end);
    off += n_tl;
    for bi in 2048 {
        assert(pkt[off + bi] == 0xFF);
    }
    off += top_len;

    let blk_cnt, n_bc, ok_bc = codec::read_i32(pkt, off);
    assert(ok_bc && blk_cnt == 0);
    off += n_bc;
    assert(off == body_end);
    chunk::release_sections(c_dark);

    // 2. Nether and End (!has_sky) remain unchanged: empty masks and 0 sky light arrays.
    let no_sky_dims: i32[2] = [-1, 1];
    for di in 2 {
        var cd = chunk::Chunk { dim: no_sky_dims[di], cx: 0, cz: 0 };
        if no_sky_dims[di] == -1 {
            dimension::generate_nether(cd, 42, 0, 0);
        } else {
            dimension::generate_end(cd, 42, 0, 0);
        }
        light::recompute_all(cd);
        var dpkt: u8[>..] = [];
        java_packets::encode_chunk_data_with_light(dpkt, cd);
        let doff0, _ = tw_skip_chunk_prefix(dpkt);
        var doff: i64 = doff0;
        let d_sm, dn_sm, dok_sm = tw_read_codec_bitset_u32(dpkt, doff);
        assert(dok_sm && d_sm == 0);
        doff += dn_sm;
        let _, dn_bm, dok_bm = tw_read_codec_bitset_u32(dpkt, doff);
        assert(dok_bm);
        doff += dn_bm;
        let d_esm, dn_esm, dok_esm = tw_read_codec_bitset_u32(dpkt, doff);
        assert(dok_esm && d_esm == 0);
        doff += dn_esm;
        let _, dn_ebm, dok_ebm = tw_read_codec_bitset_u32(dpkt, doff);
        assert(dok_ebm);
        doff += dn_ebm;
        let d_sc, _, dok_sc = codec::read_i32(dpkt, doff);
        assert(dok_sc && d_sc == 0);
        chunk::release_sections(cd);
    }
}
