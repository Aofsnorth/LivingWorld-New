// World tests: chunks, terrain determinism, BFS light, weather, hunger, LWR2 persistence, gravity ticks.
namespace test_world;

import std;
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.light;
import lw.world.weather;
import lw.world.hunger;
import lw.world.persistence;
import lw.world.world;

fn run_all() {
    test_terrain_and_chunk();
    test_lighting_bfs();
    test_weather_and_hunger();
    test_lwr2_persistence_roundtrip();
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
    // Deterministic heightmap
    for i in 256 {
        assert(c1.heightmap[i] == c2.heightmap[i]);
    }
    assert(chunk::non_air_count(c1) > 10000);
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
    let c1 = weather::tick(ws, r);
    assert(!c1);
    let c2 = weather::tick(ws, r);
    assert(c2 && weather::phase_name(ws.phase) == "rain");

    var hs = hunger::HungerState {};
    hunger::add_exhaustion(hs, 4.5);
    let res = hunger::tick(hs, 20.0, 20.0, 2);
    assert(res.changed && hs.saturation < 5.0);
    hunger::eat(hs, 4, 2.4);
    assert(hs.food == 20);
}

fn test_lwr2_persistence_roundtrip() {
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
    assert(chunk::get_block(decoded, 0, -64, 0) == blocks::BEDROCK);
}

fn test_world_ticks_and_gravity() {
    var w = world::World {};
    var cfg = config::WorldConfig { world_type: "superflat", persistence: false, always_day: false };
    world::init(w, cfg, 12345);

    // Place sand in mid-air at y=-58 (above grass at -61)
    world::set_block(w, 4, -58, 4, blocks::SAND);
    for _ in 10 { world::tick(w); }
    assert(world::get_block(w, 4, -58, 4) == blocks::AIR);
    assert(world::get_block(w, 4, -60, 4) == blocks::SAND);
    assert(w.age == 10);
}
