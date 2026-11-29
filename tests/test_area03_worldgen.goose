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

    // Verify lava ocean (Y<=31), quartz ore, gold ore, ancient debris, magma, blackstone, soul sand, and glowstone
    let blk_quartz = blocks::id_by_name("minecraft:nether_quartz_ore");
    let blk_gold = blocks::id_by_name("minecraft:nether_gold_ore");
    let blk_debris = blocks::id_by_name("minecraft:ancient_debris");
    let blk_blackstone = blocks::id_by_name("minecraft:blackstone");
    var saw_lava = false;
    var saw_quartz = false;
    var saw_gold = false;
    var saw_debris = false;
    var saw_magma = false;
    var saw_blackstone = false;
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
                        if b == blk_debris { saw_debris = true; }
                        if b == blocks::MAGMA_BLOCK { saw_magma = true; }
                        if b == blk_blackstone { saw_blackstone = true; }
                        if b == blocks::SOUL_SAND { saw_soul = true; }
                        if b == blocks::GLOWSTONE { saw_glow = true; }
                        y++;
                    }
                }
            }
        }
    }
    assert(saw_lava && saw_quartz && saw_gold && saw_debris && saw_magma && saw_blackstone && saw_soul && saw_glow);

    // Verify deterministic Nether Fortress hub has bricks, fence, stairs, spawner, and chest
    let fhub = terrain::nether_fortress_in_region(42, 0, 0);
    assert(fhub.found);
    var fch = chunk::Chunk {};
    dimension::generate_nether(fch, 42, fhub.chunk_x, fhub.chunk_z);
    let blk_nb = blocks::id_by_name("minecraft:nether_bricks");
    let blk_nbf = blocks::id_by_name("minecraft:nether_brick_fence");
    let blk_nbs = blocks::id_by_name("minecraft:nether_brick_stairs");
    let blk_spawner = blocks::id_by_name("minecraft:spawner");
    var saw_nb = false;
    var saw_nbf = false;
    var saw_nbs = false;
    var saw_spawner = false;
    var saw_fchest = false;
    for lz in 16 {
        for lx in 16 {
            var y: i32 = 40;
            while y <= 70 {
                let b = chunk::get_block(fch, lx as i32, y, lz as i32);
                if b == blk_nb { saw_nb = true; }
                if b == blk_nbf { saw_nbf = true; }
                if b == blk_nbs { saw_nbs = true; }
                if b == blk_spawner { saw_spawner = true; }
                if b == blocks::CHEST { saw_fchest = true; }
                y++;
            }
        }
    }
    assert(saw_nb && saw_nbf && saw_nbs && saw_spawner && saw_fchest);

    // Verify Nether biome vegetation & terrain features across specialty biomes
    let blk_crimson_stem = blocks::id_by_name("minecraft:crimson_stem");
    let blk_crimson_roots = blocks::id_by_name("minecraft:crimson_roots");
    let blk_weeping = blocks::id_by_name("minecraft:weeping_vines");
    let blk_warped_stem = blocks::id_by_name("minecraft:warped_stem");
    let blk_warped_roots = blocks::id_by_name("minecraft:warped_roots");
    let blk_twisting = blocks::id_by_name("minecraft:twisting_vines");
    let blk_basalt = blocks::id_by_name("minecraft:basalt");
    let blk_bone = blocks::id_by_name("minecraft:bone_block");
    let blk_soul_fire = blocks::id_by_name("minecraft:soul_fire");
    var saw_c_roots = false;
    var saw_w_roots = false;
    var saw_weeping = false;
    var saw_twisting = false;
    var saw_basalt = false;
    var saw_sfire = false;
    var saw_fungus_or_bone = false;
    var b_cx: i32 = -60;
    while b_cx <= 60 && !(saw_c_roots && saw_w_roots && saw_weeping && saw_twisting && saw_basalt && saw_sfire && saw_fungus_or_bone) {
        var b_cz: i32 = -60;
        while b_cz <= 60 {
            let b_type = terrain::pick_nether_biome(42, b_cx * 16 + 8, b_cz * 16 + 8);
            let need = (b_type == terrain::BIOME_CRIMSON_FOREST && (!saw_c_roots || !saw_weeping))
                || (b_type == terrain::BIOME_WARPED_FOREST && (!saw_w_roots || !saw_twisting))
                || (b_type == terrain::BIOME_BASALT_DELTAS && !saw_basalt)
                || (b_type == terrain::BIOME_SOUL_SAND_VALLEY && (!saw_sfire || !saw_fungus_or_bone));
            if need {
                var bch = chunk::Chunk {};
                dimension::generate_nether(bch, 42, b_cx, b_cz);
                for lz in 16 {
                    for lx in 16 {
                        var y: i32 = 30;
                        while y <= 118 {
                            let b = chunk::get_block(bch, lx as i32, y, lz as i32);
                            if b == blk_crimson_roots { saw_c_roots = true; }
                            if b == blk_warped_roots { saw_w_roots = true; }
                            if b == blk_weeping { saw_weeping = true; }
                            if b == blk_twisting { saw_twisting = true; }
                            if b == blk_basalt { saw_basalt = true; }
                            if b == blk_soul_fire { saw_sfire = true; }
                            if b == blk_crimson_stem || b == blk_warped_stem || b == blk_bone { saw_fungus_or_bone = true; }
                            y++;
                        }
                    }
                }
            }
            b_cz += 15;
        }
        b_cx += 15;
    }
    assert(saw_c_roots && saw_w_roots && saw_weeping && saw_twisting && saw_basalt && saw_sfire && saw_fungus_or_bone);
}

fn test_end_invariants_pillars_and_outer_islands() {
    // Main island at (0,0): END_STONE at (0,56,0), exit portal fountain at (0,65..68,0), wall_torch ring, BIOME_THE_END
    var e0 = chunk::Chunk {};
    var e0_dup = chunk::Chunk {};
    dimension::generate_end(e0, 42, 0, 0);
    dimension::generate_end(e0_dup, 42, 0, 0);
    assert(e0.dim == 1 && e0.generated);
    assert(chunk::get_biome_3d(e0, 4, 64, 4) == dimension::BIOME_THE_END);
    assert(chunk::get_block(e0, 0, 56, 0) == blocks::END_STONE);
    assert(chunk::get_block(e0, 0, 65, 0) == blocks::BEDROCK);
    assert(chunk::get_block(e0, 0, 68, 0) == blocks::BEDROCK);
    assert(chunk::get_block(e0, 1, 67, 0) != blocks::AIR);
    assert(chunk::get_block(e0, 0, 67, 1) != blocks::AIR);
    for i in 256 { assert(e0.heightmap[i] == e0_dup.heightmap[i]); }

    // Pillar 0 is at angle 0 on the 43-block radius ring -> world (43, 0) -> chunk (2, 0), local (11, 0)
    var ep = chunk::Chunk {};
    dimension::generate_end(ep, 42, 2, 0);
    assert(chunk::get_block(ep, 11, 70, 0) == blocks::OBSIDIAN);
    assert(chunk::get_block(ep, 11, 76, 0) == blocks::OBSIDIAN);
    assert(chunk::get_block(ep, 11, 77, 0) == blocks::BEDROCK);

    // Pillar 1 (angle 2*pi/10, radius 43 -> world (35, 25), height 79) has an iron_bars cage
    let blk_iron_bars = blocks::id_by_name("minecraft:iron_bars");
    var ep1 = chunk::Chunk {};
    dimension::generate_end(ep1, 42, 2, 1);
    assert(chunk::get_block(ep1, 3, 79, 9) == blocks::OBSIDIAN);
    assert(chunk::get_block(ep1, 3, 80, 9) == blocks::BEDROCK);
    assert(chunk::get_block(ep1, 5, 80, 9) == blk_iron_bars);
    assert(chunk::get_block(ep1, 3, 83, 9) == blk_iron_bars);

    // Void gap between radius 64 and 1000 (chunk (20, 0) => wx=320..335)
    var ev = chunk::Chunk {};
    dimension::generate_end(ev, 42, 20, 0);
    assert(chunk::non_air_count(ev) == 0);

    // Outer End islands (dist > 1000 => cx >= 63): verify END_STONE, outer biomes, and chorus plants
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

    // Deterministic grid-spaced End City tower in outer End (dist > 1000)
    let cloc = terrain::end_city_in_region(42, 4, 0);
    assert(cloc.found);
    var ec = chunk::Chunk {};
    dimension::generate_end(ec, 42, cloc.chunk_x, cloc.chunk_z);
    let blk_purpur = blocks::id_by_name("minecraft:purpur_block");
    let blk_pillar = blocks::id_by_name("minecraft:purpur_pillar");
    let blk_ebricks = blocks::id_by_name("minecraft:end_stone_bricks");
    let blk_erod = blocks::id_by_name("minecraft:end_rod");
    var saw_purpur = false;
    var saw_pillar = false;
    var saw_ebricks = false;
    var saw_erod = false;
    var saw_echest = false;
    for lz in 16 {
        for lx in 16 {
            var y: i32 = 40;
            while y <= 120 {
                let b = chunk::get_block(ec, lx as i32, y, lz as i32);
                if b == blk_purpur { saw_purpur = true; }
                if b == blk_pillar { saw_pillar = true; }
                if b == blk_ebricks { saw_ebricks = true; }
                if b == blk_erod { saw_erod = true; }
                if b == blocks::CHEST { saw_echest = true; }
                y++;
            }
        }
    }
    assert(saw_purpur && saw_pillar && saw_ebricks && saw_erod && saw_echest);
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
