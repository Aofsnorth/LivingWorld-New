// World tests: chunks, terrain, dimensions (Nether/End), light, weather, hunger,
// randomticks, redstone, crack/support, mobspawn, LWR2 & Anvil persistence.
namespace test_world;

import std;
import lw.core.config;
import lw.core.version;
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.light;
import lw.world.weather;
import lw.world.hunger;
import lw.world.persistence;
import lw.world.world;
import lw.world.randomticks;
import lw.world.redstone;
import lw.world.crack;
import lw.world.mobspawn;
import lw.dimension.dimension;
import lw.worldconvert.worldconvert;
import lw.entity.player;
import lw.entity.mob;

fn run_all() {
    test_terrain_and_chunk();
    test_nether_and_end_dimensions();
    test_lighting_bfs();
    test_weather_and_hunger();
    test_randomticks_redstone_and_support();
    test_mobspawn_director();
    test_lwr2_and_anvil_roundtrip();
    test_world_ticks_and_gravity();
    print("[PASS] test_world");
}

fn test_terrain_and_chunk() {
    var c1 = chunk::Chunk {};
    var c2 = chunk::Chunk {};
    terrain::generate_overworld(c1, 987654321, 0, 0);
    terrain::generate_overworld(c2, 987654321, 0, 0);
    assert(c1.generated && c2.generated);
    assert(chunk::get_block(c1, 0, -64, 0) == blocks::BEDROCK);
    for i in 256 {
        assert(c1.heightmap[i] == c2.heightmap[i]);
        assert(c1.biomes[i] == c2.biomes[i]);
        assert(c1.biomes[i] > 0);
    }
    assert(chunk::non_air_count(c1) > 10000);
    assert(chunk::get_biome(c1, 8, 8) == c1.biomes[8 * 16 + 8]);
}

fn test_nether_and_end_dimensions() {
    let nspec = dimension::spec(dimension::DimensionKind.Nether);
    assert(nspec.id == "minecraft:the_nether" && nspec.coordinate_scale == 8.0);
    assert(dimension::dimension_id(dimension::DimensionKind.Overworld) == 0);
    assert(dimension::dimension_id(dimension::DimensionKind.Nether) == -1);
    assert(dimension::dimension_id(dimension::DimensionKind.End) == 1);

    // Coordinate scaling: Overworld <-> Nether (8x)
    let nx, nz = dimension::scale_coords(dimension::DimensionKind.Overworld, dimension::DimensionKind.Nether, 800.0, -160.0);
    assert(nx == 100.0 && nz == -20.0);
    let ox, oz = dimension::scale_coords(dimension::DimensionKind.Nether, dimension::DimensionKind.Overworld, 100.0, -20.0);
    assert(ox == 800.0 && oz == -160.0);

    var nc = chunk::Chunk {};
    dimension::generate_nether(nc, 42, 0, 0);
    assert(chunk::get_block(nc, 0, 0, 0) == blocks::BEDROCK);
    assert(chunk::get_block(nc, 0, 127, 0) == blocks::BEDROCK);
    assert(chunk::get_biome(nc, 4, 4) == dimension::BIOME_NETHER_WASTES);

    let espec = dimension::spec(dimension::DimensionKind.End);
    assert(espec.id == "minecraft:the_end" && espec.height == 256);
    var ec = chunk::Chunk {};
    dimension::generate_end(ec, 42, 0, 0);
    assert(chunk::non_air_count(ec) > 500);
    assert(chunk::get_biome(ec, 4, 4) == dimension::BIOME_THE_END);

    // 4x5 Obsidian Nether Portal frame validation (corners optional)
    var pw = world::World {};
    world::init(pw, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    // Build X-axis portal with interior at x=2..3, y=-59..-57, z=2
    world::set_block(pw, 2, -60, 2, blocks::OBSIDIAN);
    world::set_block(pw, 3, -60, 2, blocks::OBSIDIAN);
    world::set_block(pw, 2, -56, 2, blocks::OBSIDIAN);
    world::set_block(pw, 3, -56, 2, blocks::OBSIDIAN);
    for dy in 3 {
        world::set_block(pw, 1, -59 + (dy as i32), 2, blocks::OBSIDIAN);
        world::set_block(pw, 4, -59 + (dy as i32), 2, blocks::OBSIDIAN);
    }
    assert(dimension::is_valid_nether_portal(pw, 2, -59, 2));
    // Breaking one pillar block invalidates the frame
    world::set_block(pw, 4, -58, 2, blocks::AIR);
    assert(!dimension::is_valid_nether_portal(pw, 2, -59, 2));
}

fn test_lighting_bfs() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 0, 0);
    chunk::set_block(c, 8, -60, 8, blocks::TORCH);
    light::recompute_all(c);
    assert(c.block_light[chunk::block_index(8, -60, 8)] == 14);
    assert(c.block_light[chunk::block_index(9, -60, 8)] == 13);
    assert(c.block_light[chunk::block_index(12, -60, 8)] == 10);
    assert(c.sky_light[chunk::block_index(8, 100, 8)] == 15);
    assert(c.sky_light[chunk::block_index(8, -64, 8)] == 0);
}

fn test_weather_and_hunger() {
    var r = rng { 7 };
    var ws = weather::WeatherState { phase: weather::Phase.Clear, ticks_left: 2 };
    assert(!weather::tick(ws, r));
    assert(weather::tick(ws, r) && weather::phase_name(ws.phase) == "rain");

    var hs = hunger::HungerState {};
    hunger::add_exhaustion(hs, 4.5);
    let res = hunger::tick(hs, 20.0, 20.0, 2);
    assert(res.changed && hs.saturation < 5.0);
    hunger::eat(hs, 4, 2.4);
    assert(hs.food == 20);
}

fn test_randomticks_redstone_and_support() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 11);

    // Random tick: ice next to torch melts to water
    world::set_block(w, 2, -60, 2, blocks::ICE);
    world::set_block(w, 3, -60, 2, blocks::TORCH);
    var r = rng { 3 };
    randomticks::tick_block(w, r, 2, -60, 2);
    assert(world::get_block(w, 2, -60, 2) == blocks::WATER);

    // Redstone: torch -> wire -> lamp lights lamp & powers adjacent TNT
    world::set_block(w, 5, -60, 5, blocks::REDSTONE_TORCH);
    world::set_block(w, 6, -60, 5, blocks::REDSTONE_WIRE);
    world::set_block(w, 7, -60, 5, blocks::REDSTONE_LAMP);
    world::set_block(w, 6, -60, 6, blocks::TNT);
    var r_chg: redstone::ChangedBlock[>..] = [];
    var r_tnt: redstone::ChangedBlock[>..] = [];
    let updated = redstone::propagate_collect(w, 5, -60, 5, r_chg, r_tnt);
    assert(updated == 1 && r_chg.len == 1 && world::get_block(w, 7, -60, 5) == blocks::REDSTONE_LAMP_LIT);
    assert(r_tnt.len == 1 && r_tnt[0].x == 6 && r_tnt[0].z == 6);

    // Support cascade: breaking stone under torch pops torch
    world::set_block(w, 10, -60, 10, blocks::STONE);
    world::set_block(w, 10, -59, 10, blocks::TORCH);
    world::set_block(w, 10, -60, 10, blocks::AIR);
    let popped = crack::cascade_support_break(w, 10, -60, 10);
    assert(popped == 1 && world::get_block(w, 10, -59, 10) == blocks::AIR);

    // Crack tracker
    var tr = crack::Tracker {};
    crack::update_stage(tr, 101, 1, -60, 1, 5);
    assert(tr.entries[0].stage == 5);
    for _ in 40 { crack::tick(tr); }
    assert(tr.entries[0].stage == -1);
}

fn test_mobspawn_director() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", difficulty: "normal" }, 55);
    w.daytime = 15000; // night
    var pmgr = player::Manager {};
    let _ = player::spawn_player(pmgr, "Steve", version::Edition.Java, 0.0, -60.0, 0.0, 0);
    var mstore = mob::Store {};
    var r = rng { 19 };
    let spawned = mobspawn::spawn_tick(w, pmgr, mstore, r, false);
    assert(spawned > 0 && mob::alive_count(mstore) == spawned);
}

fn test_lwr2_and_anvil_roundtrip() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 3, -2);
    chunk::set_block(c, 5, -60, 5, blocks::DIAMOND_ORE);

    var encoded: u8[>..] = [];
    persistence::encode_chunk_lwr2(c, encoded);
    assert(encoded.len > 20 && encoded[0..4] == "LWR2");

    var decoded = chunk::Chunk {};
    assert(persistence::decode_chunk_lwr2(encoded, decoded));
    assert(decoded.cx == 3 && decoded.cz == -2);
    assert(chunk::get_block(decoded, 5, -60, 5) == blocks::DIAMOND_ORE);

    // Anvil .mca roundtrip
    var mca: u8[>..] = [];
    worldconvert::encode_anvil_region_single(c, 1700000000, mca);
    assert(mca.len >= worldconvert::ANVIL_HEADER_BYTES + worldconvert::ANVIL_SECTOR_BYTES);
    var decoded_mca = chunk::Chunk {};
    assert(worldconvert::decode_anvil_chunk(mca, 3, -2, decoded_mca));
    assert(chunk::get_block(decoded_mca, 5, -60, 5) == blocks::DIAMOND_ORE);
}

fn test_world_ticks_and_gravity() {
    var w = world::World {};
    var cfg = config::WorldConfig { world_type: "superflat", persistence: false, always_day: false };
    world::init(w, cfg, 12345);

    world::set_block(w, 4, -58, 4, blocks::SAND);
    for _ in 10 { world::tick(w); }
    assert(world::get_block(w, 4, -58, 4) == blocks::AIR);
    assert(world::get_block(w, 4, -60, 4) == blocks::SAND);
    assert(w.age == 10);
}
