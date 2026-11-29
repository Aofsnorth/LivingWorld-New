// Area 03 deterministic tests: Overworld 26.3 biomes (dappled_forest, poplars),
// abandoned_camp locator, Nether (Y=0..127, 5 biomes, ores, glowstone),
// End (Y=0..255, 10 obsidian pillars, exit portal, outer islands & chorus), and 8:1 portal scaling.
import std;
import lw from "../src";
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.dimension;
import lw.world.world;

fn main() {
    test_overworld_biomes_and_determinism();
    test_abandoned_camp_locator();
    test_nether_invariants_and_biomes();
    test_end_invariants_pillars_and_outer_islands();
    test_portal_scaling_and_dimension_specs();
    print("[PASS] test_area03_worldgen (all Area 03 worldgen/biome/dimension checks passed)");
}

fn test_overworld_biomes_and_determinism() {
    // Canonical 26.3 biome registry: 67 biomes, dappled_forest at index 8
    assert(terrain::BIOME_COUNT == 67);
    assert(terrain::BIOME_BADLANDS == 0);
    assert(terrain::BIOME_DAPPLED_FOREST == 8);
    assert(terrain::BIOME_PALE_GARDEN == 40);
    assert(terrain::BIOME_SULFUR_CAVES == 54);
    assert(terrain::BIOME_WOODED_BADLANDS == 66);
    assert(blocks::biome_id_by_name("minecraft:badlands") == terrain::BIOME_BADLANDS);
    assert(blocks::biome_id_by_name("minecraft:cherry_grove") == terrain::BIOME_CHERRY_GROVE);
    assert(blocks::biome_id_by_name("minecraft:dappled_forest") == 8);
    assert(blocks::biome_id_by_name("minecraft:deep_dark") == terrain::BIOME_DEEP_DARK);
    assert(blocks::biome_id_by_name("minecraft:lush_caves") == terrain::BIOME_LUSH_CAVES);
    assert(blocks::biome_id_by_name("minecraft:pale_garden") == terrain::BIOME_PALE_GARDEN);
    assert(blocks::biome_id_by_name("minecraft:sulfur_caves") == terrain::BIOME_SULFUR_CAVES);
    assert(blocks::biome_id_by_name("minecraft:the_void") == terrain::BIOME_THE_VOID);
    assert(blocks::biome_id_by_name("minecraft:wooded_badlands") == terrain::BIOME_WOODED_BADLANDS);
    assert(blocks::biome_id_by_name("minecraft:basalt_deltas") == terrain::BIOME_BASALT_DELTAS);
    assert(blocks::biome_id_by_name("minecraft:crimson_forest") == terrain::BIOME_CRIMSON_FOREST);
    assert(blocks::biome_id_by_name("minecraft:nether_wastes") == terrain::BIOME_NETHER_WASTES);
    assert(blocks::biome_id_by_name("minecraft:soul_sand_valley") == terrain::BIOME_SOUL_SAND_VALLEY);
    assert(blocks::biome_id_by_name("minecraft:warped_forest") == terrain::BIOME_WARPED_FOREST);
    assert(blocks::biome_id_by_name("minecraft:end_barrens") == terrain::BIOME_END_BARRENS);
    assert(blocks::biome_id_by_name("minecraft:end_highlands") == terrain::BIOME_END_HIGHLANDS);
    assert(blocks::biome_id_by_name("minecraft:end_midlands") == terrain::BIOME_END_MIDLANDS);
    assert(blocks::biome_id_by_name("minecraft:small_end_islands") == terrain::BIOME_SMALL_END_ISLANDS);
    assert(blocks::biome_id_by_name("minecraft:the_end") == terrain::BIOME_THE_END);

    // 26.3 Wilderness Bound poplar & shrub blocks exist in canonical table
    assert(blocks::id_by_name("minecraft:poplar_log") != blocks::AIR);
    assert(blocks::id_by_name("minecraft:orange_poplar_leaves") != blocks::AIR);
    assert(blocks::id_by_name("minecraft:yellow_poplar_leaves") != blocks::AIR);
    assert(blocks::id_by_name("minecraft:red_poplar_leaves") != blocks::AIR);
    assert(blocks::RED_SHRUB != blocks::AIR);

    // Upstream SteelMC bridge exposes only Overworld
    assert(!terrain::has_native_nether_end());

    // Overworld determinism (SteelMC when available, fallback otherwise)
    var c1 = chunk::Chunk {};
    var c2 = chunk::Chunk {};
    terrain::generate_overworld(c1, 26032026, 1, -1);
    terrain::generate_overworld(c2, 26032026, 1, -1);
    assert(c1.generated && c2.generated);
    assert(chunk::get_block(c1, 0, -64, 0) == blocks::BEDROCK);
    for i in chunk::BIOME_COUNT {
        assert(c1.biomes[i] == c2.biomes[i]);
        assert(c1.biomes[i] < 67);
    }
    for i in 256 {
        assert(c1.heightmap[i] == c2.heightmap[i]);
    }
    for ly in 16 {
        assert(chunk::get_block(c1, 3, -64 + (ly as i32), 7) == chunk::get_block(c2, 3, -64 + (ly as i32), 7));
    }

    // Pure-Goose fallback determinism & dappled_forest reachability
    var f1 = chunk::Chunk {};
    var f2 = chunk::Chunk {};
    terrain::generate_overworld_fallback(f1, 77777, 0, 0);
    terrain::generate_overworld_fallback(f2, 77777, 0, 0);
    for i in 256 { assert(f1.heightmap[i] == f2.heightmap[i]); }
    for i in chunk::BIOME_COUNT { assert(f1.biomes[i] == f2.biomes[i]); }

    var saw_dappled = false;
    var sx: i32 = -4000;
    while sx <= 4000 && !saw_dappled {
        var sz: i32 = -4000;
        while sz <= 4000 && !saw_dappled {
            let _, b = terrain::column_height_and_biome(77777, sx, sz);
            if b == terrain::BIOME_DAPPLED_FOREST { saw_dappled = true; }
            sz += 160;
        }
        sx += 160;
    }
    assert(saw_dappled);
}

fn test_abandoned_camp_locator() {
    assert(terrain::ABANDONED_CAMP_SPACING == 24);
    assert(terrain::ABANDONED_CAMP_SEPARATION == 8);
    let loc1 = terrain::locate_nearest_abandoned_camp(12345, 0, 0, 128);
    let loc2 = terrain::locate_nearest_abandoned_camp(12345, 0, 0, 128);
    assert(loc1.found && loc2.found);
    assert(loc1.chunk_x == loc2.chunk_x && loc1.chunk_z == loc2.chunk_z);
    assert(loc1.block_x == loc1.chunk_x * 16 + 8 && loc1.block_z == loc1.chunk_z * 16 + 8);
    assert(loc1.biome < 67);
}

fn test_nether_invariants_and_biomes() {
    var nc1 = chunk::Chunk {};
    var nc2 = chunk::Chunk {};
    dimension::generate_nether(nc1, 42, 0, 0);
    dimension::generate_nether(nc2, 42, 0, 0);
    assert(nc1.dim == -1 && nc1.generated);

    // Bedrock floor at Y=0, bedrock roof at Y=127, and empty above Y=127
    for lz in 16 {
        for lx in 16 {
            let x = lx as i32;
            let z = lz as i32;
            assert(chunk::get_block(nc1, x, 0, z) == blocks::BEDROCK);
            assert(chunk::get_block(nc1, x, 127, z) == blocks::BEDROCK);
            assert(chunk::get_block(nc1, x, 128, z) == blocks::AIR);
            assert(chunk::get_block(nc1, x, 200, z) == blocks::AIR);
            assert(chunk::get_block(nc1, x, 64, z) == chunk::get_block(nc2, x, 64, z));
        }
    }
    for i in chunk::BIOME_COUNT {
        assert(nc1.biomes[i] == nc2.biomes[i]);
    }
    assert(chunk::get_biome_3d(nc1, 4, 64, 4) == dimension::BIOME_NETHER_WASTES);

    // Verify all 5 Nether biomes are reachable via pick_nether_biome
    var saw_wastes = false;
    var saw_ssv = false;
    var saw_crimson = false;
    var saw_warped = false;
    var saw_basalt = false;
    var wx: i32 = -3000;
    while wx <= 3000 {
        var wz: i32 = -3000;
        while wz <= 3000 {
            let b = terrain::pick_nether_biome(42, wx, wz);
            if b == terrain::BIOME_NETHER_WASTES { saw_wastes = true; }
            if b == terrain::BIOME_SOUL_SAND_VALLEY { saw_ssv = true; }
            if b == terrain::BIOME_CRIMSON_FOREST { saw_crimson = true; }
            if b == terrain::BIOME_WARPED_FOREST { saw_warped = true; }
            if b == terrain::BIOME_BASALT_DELTAS { saw_basalt = true; }
            wz += 120;
        }
        wx += 120;
    }
    assert(saw_wastes && saw_ssv && saw_crimson && saw_warped && saw_basalt);

    // Verify lava ocean (Y<=31), quartz ore, gold ore, soul sand, and glowstone appear across sample chunks
    let blk_quartz = blocks::id_by_name("minecraft:nether_quartz_ore");
    let blk_gold = blocks::id_by_name("minecraft:nether_gold_ore");
    var saw_lava = false;
    var saw_quartz = false;
    var saw_gold = false;
    var saw_soul = false;
    var saw_glow = false;
    for cz_i in 4 {
        for cx_i in 4 {
            var ch = chunk::Chunk {};
            dimension::generate_nether(ch, 42, cx_i as i32, cz_i as i32);
            for lz in 16 {
                for lx in 16 {
                    var y: i32 = 1;
                    while y <= 126 {
                        let b = chunk::get_block(ch, lx as i32, y, lz as i32);
                        if b == blocks::LAVA && y <= 31 { saw_lava = true; }
                        if b == blk_quartz { saw_quartz = true; }
                        if b == blk_gold { saw_gold = true; }
                        if b == blocks::SOUL_SAND { saw_soul = true; }
                        if b == blocks::GLOWSTONE { saw_glow = true; }
                        y++;
                    }
                }
            }
        }
    }
    assert(saw_lava && saw_quartz && saw_gold && saw_soul && saw_glow);
}

fn test_end_invariants_pillars_and_outer_islands() {
    // Main island at (0,0): END_STONE at (0,56,0), exit portal fountain at (0,65..68,0), BIOME_THE_END
    var e0 = chunk::Chunk {};
    var e0_dup = chunk::Chunk {};
    dimension::generate_end(e0, 42, 0, 0);
    dimension::generate_end(e0_dup, 42, 0, 0);
    assert(e0.dim == 1 && e0.generated);
    assert(chunk::get_biome_3d(e0, 4, 64, 4) == dimension::BIOME_THE_END);
    assert(chunk::get_block(e0, 0, 56, 0) == blocks::END_STONE);
    assert(chunk::get_block(e0, 0, 65, 0) == blocks::BEDROCK);
    assert(chunk::get_block(e0, 0, 68, 0) == blocks::BEDROCK);
    for i in 256 { assert(e0.heightmap[i] == e0_dup.heightmap[i]); }

    // Pillar 0 is at angle 0 -> world (42, 0) -> chunk (2, 0), local (10, 0)
    var ep = chunk::Chunk {};
    dimension::generate_end(ep, 42, 2, 0);
    assert(chunk::get_block(ep, 10, 70, 0) == blocks::OBSIDIAN);
    assert(chunk::get_block(ep, 10, 76, 0) == blocks::OBSIDIAN);
    assert(chunk::get_block(ep, 10, 77, 0) == blocks::BEDROCK);

    // Void gap between radius 64 and 1000 (chunk (20, 0) => wx=320..335)
    var ev = chunk::Chunk {};
    dimension::generate_end(ev, 42, 20, 0);
    assert(chunk::non_air_count(ev) == 0);

    // Outer End islands (radius >= 1000 => cx >= 63): verify END_STONE, outer biomes, and chorus plants
    let blk_chorus_plant = blocks::id_by_name("minecraft:chorus_plant");
    let blk_chorus_flower = blocks::id_by_name("minecraft:chorus_flower");
    var saw_outer_stone = false;
    var saw_chorus_plant = false;
    var saw_chorus_flower = false;
    var saw_outer_biome = false;
    var cx: i32 = 64;
    while cx < 96 && !(saw_outer_stone && saw_chorus_plant && saw_chorus_flower && saw_outer_biome) {
        var eo = chunk::Chunk {};
        dimension::generate_end(eo, 42, cx, 0);
        if chunk::non_air_count(eo) > 0 {
            for lz in 16 {
                for lx in 16 {
                    var y: i32 = 30;
                    while y <= 90 {
                        let b = chunk::get_block(eo, lx as i32, y, lz as i32);
                        if b == blocks::END_STONE { saw_outer_stone = true; }
                        if b == blk_chorus_plant { saw_chorus_plant = true; }
                        if b == blk_chorus_flower { saw_chorus_flower = true; }
                        y++;
                    }
                }
            }
            for i in chunk::BIOME_COUNT {
                let bi = eo.biomes[i];
                if bi == dimension::BIOME_END_HIGHLANDS || bi == dimension::BIOME_END_MIDLANDS || bi == dimension::BIOME_END_BARRENS {
                    saw_outer_biome = true;
                }
            }
        }
        cx++;
    }
    assert(saw_outer_stone && saw_outer_biome && saw_chorus_plant && saw_chorus_flower);
}

fn test_portal_scaling_and_dimension_specs() {
    let ow = dimension::spec(dimension::DimensionKind.Overworld);
    let ne = dimension::spec(dimension::DimensionKind.Nether);
    let en = dimension::spec(dimension::DimensionKind.End);

    assert(ow.min_y == -64 && ow.height == 384 && ow.sea_level == 63 && ow.coordinate_scale == 1.0);
    assert(ne.min_y == 0 && ne.height == 128 && ne.sea_level == 31 && ne.coordinate_scale == 8.0 && ne.has_ceiling);
    assert(en.min_y == 0 && en.height == 256 && en.sea_level == 0 && en.coordinate_scale == 1.0 && !en.has_ceiling);

    // 8:1 Overworld <-> Nether scaling (positive & negative coordinates)
    let nx1, nz1 = dimension::scale_coords(dimension::DimensionKind.Overworld, dimension::DimensionKind.Nether, 800.0, -160.0);
    assert(nx1 == 100.0 && nz1 == -20.0);
    let ox1, oz1 = dimension::scale_coords(dimension::DimensionKind.Nether, dimension::DimensionKind.Overworld, 100.0, -20.0);
    assert(ox1 == 800.0 && oz1 == -160.0);

    let nx2, nz2 = dimension::scale_coords(dimension::DimensionKind.Overworld, dimension::DimensionKind.Nether, -1024.0, 512.0);
    assert(nx2 == -128.0 && nz2 == 64.0);
    let ox2, oz2 = dimension::scale_coords(dimension::DimensionKind.Nether, dimension::DimensionKind.Overworld, -128.0, 64.0);
    assert(ox2 == -1024.0 && oz2 == 512.0);

    // Portal transitions
    let nid, ntx, nty, ntz = dimension::portal_transition(dimension::DimensionKind.Overworld, dimension::DimensionKind.Nether, 800.0, 10.0, -160.0);
    assert(nid == world::DIM_NETHER && ntx == 100.0 && nty == 34.0 && ntz == -20.0);
    let nid2, _, nty2, _ = dimension::portal_transition(dimension::DimensionKind.Overworld, dimension::DimensionKind.Nether, 0.0, 200.0, 0.0);
    assert(nid2 == world::DIM_NETHER && nty2 == 120.0);

    let eid, etx, ety, etz = dimension::portal_transition(dimension::DimensionKind.Overworld, dimension::DimensionKind.End, 50.0, 70.0, -30.0);
    assert(eid == world::DIM_END && etx == 100.5 && ety == 49.0 && etz == 0.5);
}
