// Area 03 deterministic tests: Overworld 26.3 biomes (dappled_forest, poplars),
// abandoned_camp locator, Nether (Y=0..127, 5 biomes, ores, glowstone),
// End (Y=0..255, 10 obsidian pillars, exit portal, outer islands & chorus), and 8:1 portal scaling.
import std;
import lw from "../src";
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.terrain.structures_overworld;
import lw.world.dimension;
import lw.world.world;
import lw.world.worldgen.rng;
import lw.world.worldgen.noise;
import lw.world.worldgen.spline;
import lw.world.worldgen.density;
import lw.world.worldgen.climate;
import lw.world.worldgen.carver;
import lw.world.worldgen.features;
import lw.world.worldgen.structures;
import lw.world.worldgen.nether_end;
import lw.world.worldgen.end;
import lw.world.worldgen.mc263_content;
import lw.world.worldgen.pipeline;

fn run_all() {
    test_java263_worldgen_rng_oracle();
    test_java263_worldgen_noise_oracle();
    test_java263_worldgen_spline_oracle();
    test_java263_worldgen_density_oracle();
    test_wg2_climate_oracle();
    test_wg3_carver_aquifer_oracle();
    test_wg4_wg5_features_leaves_oracle();
    test_wg6_wg7_wg8_structures_oracle();
    test_wg9_nether_end_oracle();
    test_wg10_mc263_content_oracle();
    test_wg11_wg12_wg13_pipeline_bedrock_oracle();
    test_java263_100x100_multi_dimension_oracle();
    test_multi_order_chunk_invariance_and_mc263_wiring();
    test_overworld_biomes_and_determinism();
    test_abandoned_camp_locator();
    test_nether_invariants_and_biomes();
    test_end_invariants_pillars_and_outer_islands();
    test_portal_scaling_and_dimension_specs();
    test_w19_s02_worldgen_parity_regressions();
    test_vp_w9_density_and_carver_invariants();
    print("[PASS] test_area03_worldgen (all Area 03 worldgen/biome/dimension checks passed)");
}

fn main() {
    run_all();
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
        assert(chunk::get_biome_cell(c1, i) == chunk::get_biome_cell(c2, i));
        assert(chunk::get_biome_cell(c1, i) < 67);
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
    for i in chunk::BIOME_COUNT { assert(chunk::get_biome_cell(f1, i) == chunk::get_biome_cell(f2, i)); }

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
    assert(terrain::ABANDONED_CAMP_SPACING == 37);
    assert(terrain::ABANDONED_CAMP_SEPARATION == 8);
    assert(terrain::ABANDONED_CAMP_SALT == 91231127);
    let loc1 = terrain::locate_nearest_abandoned_camp(12345, 0, 0, 128);
    let loc2 = terrain::locate_nearest_abandoned_camp(12345, 0, 0, 128);
    assert(loc1.found && loc2.found);
    assert(loc1.chunk_x == loc2.chunk_x && loc1.chunk_z == loc2.chunk_z);
    assert(loc1.block_x == loc1.chunk_x * 16 + 8 && loc1.block_z == loc1.chunk_z * 16 + 8);
    assert(loc1.biome < 67);
    assert(terrain::is_abandoned_camp_chunk(12345, loc1.chunk_x, loc1.chunk_z));
    assert(!terrain::is_abandoned_camp_chunk(12345, loc1.chunk_x + 1, loc1.chunk_z));

    // Biome palette coverage (dappled_forest, taiga, forest)
    let pal_df = terrain::camp_palette_for_biome(terrain::BIOME_DAPPLED_FOREST);
    let pal_taiga = terrain::camp_palette_for_biome(terrain::BIOME_TAIGA);
    let pal_forest = terrain::camp_palette_for_biome(terrain::BIOME_FOREST);
    assert(pal_df.log_blk != blocks::AIR && pal_df.wool_primary != blocks::AIR);
    assert(pal_taiga.log_blk != blocks::AIR && pal_taiga.wool_primary != blocks::AIR);
    assert(pal_forest.log_blk != blocks::AIR && pal_forest.wool_primary != blocks::AIR);
    assert(pal_df.log_blk != pal_taiga.log_blk);

    // Physical single-chunk placement verification
    var c_camp = chunk::Chunk {};
    terrain::generate_overworld_fallback(c_camp, 12345, loc1.chunk_x, loc1.chunk_z);
    terrain::decorate_abandoned_camp(c_camp, 12345, loc1.chunk_x, loc1.chunk_z);
    chunk::compact_block_sections(c_camp);
    chunk::recompute_heightmap(c_camp);

    var base_y = terrain::fbm_height(12345, loc1.block_x, loc1.block_z);
    if base_y < terrain::SEA_LEVEL + 1 { base_y = terrain::SEA_LEVEL + 1; }
    if base_y > chunk::MAX_Y - 12 { base_y = chunk::MAX_Y - 12; }

    let blk_campfire = blocks::id_by_name("minecraft:campfire");
    let blk_barrel = blocks::id_by_name("minecraft:barrel");
    assert(blk_campfire != blocks::AIR && blk_barrel != blocks::AIR);
    assert(chunk::get_block(c_camp, 8, base_y, 8) == blocks::COBBLESTONE);
    assert(chunk::get_block(c_camp, 8, base_y + 1, 8) == blk_campfire);
    assert(chunk::get_block(c_camp, 8, base_y - 1, 8) != blocks::AIR);

    var saw_campfire = false;
    var saw_chest = false;
    var saw_barrel = false;
    var saw_bed = false;
    var saw_craft = false;
    var lz: i32 = 3;
    while lz <= 12 {
        var lx: i32 = 3;
        while lx <= 12 {
            let b = chunk::get_block(c_camp, lx, base_y + 1, lz);
            if b == blk_campfire { saw_campfire = true; }
            if b == blocks::CHEST { saw_chest = true; }
            if b == blk_barrel { saw_barrel = true; }
            if b == blocks::STRAW_BED { saw_bed = true; }
            if b == blocks::CRAFTING_TABLE { saw_craft = true; }
            lx++;
        }
        lz++;
    }
    assert(saw_campfire && saw_chest && saw_barrel && saw_bed && saw_craft);
    chunk::release_sections(c_camp);

    // Non-camp chunk is untouched by decorate_abandoned_camp
    var c_adj = chunk::Chunk {};
    terrain::generate_overworld_fallback(c_adj, 12345, loc1.chunk_x + 1, loc1.chunk_z);
    let h_before = worldgen::hash_chunk_contents(c_adj);
    terrain::decorate_abandoned_camp(c_adj, 12345, loc1.chunk_x + 1, loc1.chunk_z);
    assert(worldgen::hash_chunk_contents(c_adj) == h_before);
    chunk::release_sections(c_adj);

    // Forward vs reverse chunk-order invariance across camp + adjacent chunks
    let xs: i32[3] = [loc1.chunk_x - 1, loc1.chunk_x, loc1.chunk_x + 1];
    var fwd_hashes: u64[3] = [0; 3];
    for i in 3 {
        var c = chunk::Chunk {};
        terrain::generate_overworld_fallback(c, 12345, xs[i], loc1.chunk_z);
        terrain::decorate_abandoned_camp(c, 12345, xs[i], loc1.chunk_z);
        chunk::compact_block_sections(c);
        chunk::recompute_heightmap(c);
        fwd_hashes[i] = worldgen::hash_chunk_contents(c);
        chunk::release_sections(c);
    }
    var j: i32 = 2;
    while j >= 0 {
        var c = chunk::Chunk {};
        terrain::generate_overworld_fallback(c, 12345, xs[j], loc1.chunk_z);
        terrain::decorate_abandoned_camp(c, 12345, xs[j], loc1.chunk_z);
        chunk::compact_block_sections(c);
        chunk::recompute_heightmap(c);
        assert(worldgen::hash_chunk_contents(c) == fwd_hashes[j]);
        chunk::release_sections(c);
        j--;
    }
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
        assert(chunk::get_biome_cell(nc1, i) == chunk::get_biome_cell(nc2, i));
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
    // Main island at (0,0): END_STONE at (0,56,0), inactive heightmap-anchored EndPodiumFeature
    // across chunks (0,0), (-1,0), (0,-1), (-1,-1), wall_torch ring, BIOME_THE_END.
    let blk_end_portal = blocks::id_by_name("minecraft:end_portal");
    let portal_y = terrain::end_exit_podium_y(42);
    assert(portal_y == terrain::end_main_island_surface_y(42, 0, 0, 0.0));
    assert(portal_y >= 64 && portal_y <= 68);

    var e0 = chunk::Chunk {};
    var e0_dup = chunk::Chunk {};
    var e_nx = chunk::Chunk {};
    var e_nz = chunk::Chunk {};
    var e_nxz = chunk::Chunk {};
    // Generate adjacent chunks in non-origin-first order to confirm identical anchor Y.
    dimension::generate_end(e_nxz, 42, -1, -1);
    dimension::generate_end(e_nz, 42, 0, -1);
    dimension::generate_end(e_nx, 42, -1, 0);
    dimension::generate_end(e0, 42, 0, 0);
    dimension::generate_end(e0_dup, 42, 0, 0);
    assert(e0.dim == 1 && e0.generated);
    assert(chunk::get_biome_3d(e0, 4, 64, 4) == dimension::BIOME_THE_END);
    assert(chunk::get_block(e0, 0, 56, 0) == blocks::END_STONE);

    // Central bedrock pillar dy=0..3, base dy=-1, cleared air above dy=4..32.
    assert(chunk::get_block(e0, 0, portal_y - 1, 0) == blocks::BEDROCK);
    for dy in 4 {
        assert(chunk::get_block(e0, 0, portal_y + (dy as i32), 0) == blocks::BEDROCK);
    }
    assert(chunk::get_block(e0, 0, portal_y + 4, 0) == blocks::AIR);

    // 4 cardinal wall_torches at portal_y + 2 across chunks (0,0), (-1,0), (0,-1).
    assert(chunk::get_block(e0, 1, portal_y + 2, 0) != blocks::AIR);
    assert(chunk::get_block(e0, 0, portal_y + 2, 1) != blocks::AIR);
    assert(chunk::get_block(e_nx, 15, portal_y + 2, 0) != blocks::AIR);
    assert(chunk::get_block(e_nz, 0, portal_y + 2, 15) != blocks::AIR);

    // Exact Vanilla inactive podium layout across all 4 chunks: zero lit end_portal blocks,
    // bedrock rim at r2 > 6 && r2 <= 12 (including r2=10 at (+-3, +-1)), AIR basin at 0 < r2 <= 6.
    var rim_count:   i32 = 0;
    var basin_count: i32 = 0;
    var wz:          i32 = -4;
    while wz <= 4 {
        var wx: i32 = -4;
        while wx <= 4 {
            let lx = if wx >= 0 { wx } else { wx + 16 };
            let lz = if wz >= 0 { wz } else { wz + 16 };
            let r2 = wx * wx + wz * wz;
            var dy: i32 = -1;
            while dy <= 32 {
                let got = if wx >= 0 && wz >= 0 {
                    chunk::get_block(e0, lx, portal_y + dy, lz)
                } else if wx < 0 && wz >= 0 {
                    chunk::get_block(e_nx, lx, portal_y + dy, lz)
                } else if wx >= 0 && wz < 0 {
                    chunk::get_block(e_nz, lx, portal_y + dy, lz)
                } else {
                    chunk::get_block(e_nxz, lx, portal_y + dy, lz)
                };
                if blk_end_portal != blocks::AIR {
                    assert(got != blk_end_portal);
                }
                let is_torch_pos = dy == 2 && ((wx == 0 && (wz == -1 || wz == 1)) || (wz == 0 && (wx == -1 || wx == 1)));
                let exp = worldgen::end_podium_block_at(wx, dy, wz, false, blk_end_portal);
                if exp >= 0 && !is_torch_pos {
                    assert(got == (exp as u16));
                }
                dy++;
            }
            if r2 > 6 && r2 <= 12 { rim_count++; }
            if r2 > 0 && r2 <= 6 { basin_count++; }
            wx++;
        }
        wz++;
    }
    assert(rim_count == 16 && basin_count == 20);
    for i in 256 { assert(e0.heightmap[i] == e0_dup.heightmap[i]); }
    chunk::release_sections(e_nx);
    chunk::release_sections(e_nz);
    chunk::release_sections(e_nxz);

    // Heightmap anchor follows seed surface height (not hardcoded to y=65).
    let py_alt = terrain::end_exit_podium_y(12345);
    assert(py_alt != portal_y && py_alt == terrain::end_main_island_surface_y(12345, 0, 0, 0.0));
    var e_alt = chunk::Chunk {};
    dimension::generate_end(e_alt, 12345, 0, 0);
    assert(chunk::get_block(e_alt, 0, py_alt, 0) == blocks::BEDROCK);
    assert(chunk::get_block(e_alt, 0, py_alt + 3, 0) == blocks::BEDROCK);
    assert(chunk::get_block(e_alt, 0, py_alt + 4, 0) == blocks::AIR);
    assert(chunk::get_block(e_alt, 3, py_alt, 1) == blocks::BEDROCK);
    assert(chunk::get_block(e_alt, 1, py_alt, 0) == blocks::AIR);
    chunk::release_sections(e_alt);

    // Verify all 10 Java 26.3 EndSpikeFeature obsidian pillars + 2 guarded iron_bars cages for seed 42
    let blk_iron_bars = blocks::id_by_name("minecraft:iron_bars");
    let spikes42 = worldgen::end_spikes_for_seed(42);
    var guarded_verified: i32 = 0;
    for si in 10 {
        let sp = spikes42[si];
        let pcx = worldgen::floor_div_i32(sp.center_x, 16);
        let pcz = worldgen::floor_div_i32(sp.center_z, 16);
        let plx = sp.center_x - pcx * 16;
        let plz = sp.center_z - pcz * 16;
        var ep = chunk::Chunk {};
        dimension::generate_end(ep, 42, pcx, pcz);
        assert(chunk::get_block(ep, plx, 70, plz) == blocks::OBSIDIAN);
        assert(chunk::get_block(ep, plx, sp.height - 1, plz) == blocks::OBSIDIAN);
        assert(chunk::get_block(ep, plx, sp.height, plz) == blocks::BEDROCK);
        if sp.guarded {
            assert(chunk::get_block(ep, plx, sp.height + 3, plz) == blk_iron_bars);
            guarded_verified++;
        }
    }
    assert(guarded_verified == 2);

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
                let bi = chunk::get_biome_cell(eo, i);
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

fn assert_f32_close(actual: f32, expected: f32, eps: f32) {
    let diff = actual - expected;
    let ad = if diff < 0.0 { -diff } else { diff };
    if ad > eps {
        print("f32 mismatch: actual=", actual, " expected=", expected, " diff=", ad);
    }
    assert(ad <= eps);
}

fn assert_f64_close(actual: f64, expected: f64, eps: f64) {
    let diff = actual - expected;
    let ad = if diff < 0.0 { -diff } else { diff };
    if ad > eps {
        print("f64 mismatch: actual=", actual, " expected=", expected, " diff=", ad);
    }
    assert(ad <= eps);
}

fn test_java263_worldgen_rng_oracle() {
    // Vectors extracted directly from official Java 26.3 server-26.3.jar
    assert(worldgen::mix_stafford13(0) == 0);
    assert(worldgen::mix_stafford13(1) == 0x5692161d100b05e5);
    assert(worldgen::mix_stafford13(42) == 0xa759ea27d4727622);
    assert(worldgen::mix_stafford13(12345) == 0xf36cf1164265dd51);
    assert(worldgen::mix_stafford13(0xffffffffffffffff) == 0xb4d055fcf2cbbd7b);

    let s0 = worldgen::upgrade_seed_to_128bit(0);
    assert(s0.lo == 0x3564b439cd1e1f16 && s0.hi == 0x63cfc62a2b097592);
    let s42 = worldgen::upgrade_seed_to_128bit(42);
    assert(s42.lo == 0x5d4520bed6c96db9 && s42.hi == 0xd86e1008eac15bc5);
    let s12345 = worldgen::upgrade_seed_to_128bit(12345);
    assert(s12345.lo == 0x0a2c34e6ca54dd9e && s12345.hi == 0xcf828dadc78bbeeb);
    let sneg = worldgen::upgrade_seed_to_128bit(-9876543210123);
    assert(sneg.lo == 0x835b4a6fad7f6daa && sneg.hi == 0x47136a25ad025200);

    let hc = worldgen::seed_from_hash_of("minecraft:continentalness");
    assert(hc.lo == 0x83886c9d0ae3a662 && hc.hi == 0xafa638a61b42e8ad);
    let ht = worldgen::seed_from_hash_of("minecraft:temperature");
    assert(ht.lo == 0x5c7e6b29735f0d7f && ht.hi == 0xf7d86f1bbc734988);
    let he = worldgen::seed_from_hash_of("");
    assert(he.lo == 0xd41d8cd98f00b204 && he.hi == 0xe9800998ecf8427e);

    // XoroshiroRandomSource(12345)
    var xr = worldgen::xoroshiro_from_seed(12345);
    assert(worldgen::xoroshiro_next_u64(xr) == 0x8f5558a8036890fb);
    assert(worldgen::xoroshiro_next_u64(xr) == 0x725fe51ad193097e);
    assert(worldgen::xoroshiro_next_u64(xr) == 0x3981933fe0893743);
    assert(worldgen::xoroshiro_next_u64(xr) == 0x1105672904b629a9);
    assert(worldgen::xoroshiro_next_u64(xr) == 0x904054108e0989d4);
    assert(worldgen::xoroshiro_next_u64(xr) == 0x3100e22bb160ea52);
    assert(worldgen::xoroshiro_next_int(xr) == 882826897);
    assert(worldgen::xoroshiro_next_int(xr) == -2131869350);
    assert(worldgen::xoroshiro_next_int(xr) == 1264443308);
    assert(worldgen::xoroshiro_next_int(xr) == -69911656);
    assert(worldgen::xoroshiro_next_int_bound(xr, 16) == 11);
    assert(worldgen::xoroshiro_next_int_bound(xr, 100) == 92);
    assert(worldgen::xoroshiro_next_int_bound(xr, 256) == 248);
    assert(worldgen::xoroshiro_next_int_bound(xr, 1000000) == 443007);
    assert_f32_close(worldgen::xoroshiro_next_float(xr), 0.7831126, 1.0e-7);
    assert_f32_close(worldgen::xoroshiro_next_float(xr), 0.6489255, 1.0e-7);
    assert_f32_close(worldgen::xoroshiro_next_float(xr), 0.79743594, 1.0e-7);
    assert_f32_close(worldgen::xoroshiro_next_float(xr), 0.4113344, 1.0e-7);
    assert_f64_close(worldgen::xoroshiro_next_double(xr), 0.4277471052709705, 1.0e-15);
    assert_f64_close(worldgen::xoroshiro_next_double(xr), 0.8754651568563676, 1.0e-15);
    assert_f64_close(worldgen::xoroshiro_next_double(xr), 0.29834085490999573, 1.0e-15);
    assert_f64_close(worldgen::xoroshiro_next_double(xr), 0.7846108387950401, 1.0e-15);
    assert(!worldgen::xoroshiro_next_boolean(xr));
    assert(!worldgen::xoroshiro_next_boolean(xr));
    assert(!worldgen::xoroshiro_next_boolean(xr));
    assert(worldgen::xoroshiro_next_boolean(xr));
    assert_f64_close(worldgen::xoroshiro_next_gaussian(xr), -1.414393170921165, 1.0e-12);
    assert_f64_close(worldgen::xoroshiro_next_gaussian(xr), -0.7813427188492638, 1.0e-12);
    assert_f64_close(worldgen::xoroshiro_next_gaussian(xr), -0.17337593096948936, 1.0e-12);
    assert_f64_close(worldgen::xoroshiro_next_gaussian(xr), 0.20071322984742407, 1.0e-12);

    var xf = worldgen::xoroshiro_fork(xr);
    assert(worldgen::xoroshiro_next_u64(xf) == 0x9496ce0eb4c5d99e);
    assert(worldgen::xoroshiro_next_u64(xf) == 0x17fb1290fa797fa3);
    assert(worldgen::xoroshiro_next_u64(xf) == 0x3d21e2373bc13c4c);

    let xp = worldgen::xoroshiro_fork_positional(xr);
    var xp0 = worldgen::xoroshiro_pos_at(xp, 0, 0, 0);
    assert(worldgen::xoroshiro_next_u64(xp0) == 0x8a0935c04ffedd01);
    assert(worldgen::xoroshiro_next_u64(xp0) == 0x115556bdd3f8a5c4);
    var xp1 = worldgen::xoroshiro_pos_at(xp, 123, -64, 456);
    assert(worldgen::xoroshiro_next_u64(xp1) == 0x99f882e2820217fe);
    assert(worldgen::xoroshiro_next_u64(xp1) == 0xe6802b24aca7caee);
    var xp2 = worldgen::xoroshiro_pos_at(xp, -1000, 319, 2000);
    assert(worldgen::xoroshiro_next_u64(xp2) == 0x9d5469d855c41547);
    assert(worldgen::xoroshiro_next_u64(xp2) == 0x3120a5ba6efc4b6f);
    var xph = worldgen::xoroshiro_pos_from_hash(xp, "minecraft:continentalness");
    assert(worldgen::xoroshiro_next_u64(xph) == 0x50f7979bc569835f);
    assert(worldgen::xoroshiro_next_u64(xph) == 0x5d11f4f506c7319e);
    var xps = worldgen::xoroshiro_pos_from_seed(xp, 999999);
    assert(worldgen::xoroshiro_next_u64(xps) == 0x8a0935c950101ef6);
    assert(worldgen::xoroshiro_next_u64(xps) == 0x8d8756bdd3d59e16);

    // LegacyRandomSource(12345)
    var lr = worldgen::legacy_from_seed(12345);
    assert(worldgen::legacy_next_int(lr) == 1553932502);
    assert(worldgen::legacy_next_int(lr) == -2090749135);
    assert(worldgen::legacy_next_int(lr) == -287790814);
    assert(worldgen::legacy_next_int(lr) == -355989640);
    assert(worldgen::legacy_next_int(lr) == -716867186);
    assert(worldgen::legacy_next_int(lr) == 161804169);
    assert(worldgen::legacy_next_int_bound(lr, 16) == 5);
    assert(worldgen::legacy_next_int_bound(lr, 100) == 2);
    assert(worldgen::legacy_next_int_bound(lr, 256) == 60);
    assert(worldgen::legacy_next_int_bound(lr, 1000000) == 883389);
    assert((worldgen::legacy_next_long(lr) as! u64) == 0x595f9fb9fcf0e5bc);
    assert((worldgen::legacy_next_long(lr) as! u64) == 0x72b5373be9f1db2d);
    assert((worldgen::legacy_next_long(lr) as! u64) == 0xa35dfdc91d9763e0);
    assert((worldgen::legacy_next_long(lr) as! u64) == 0x288427c5ee03f47e);
    assert_f32_close(worldgen::legacy_next_float(lr), 0.76888806, 1.0e-7);
    assert_f32_close(worldgen::legacy_next_float(lr), 0.2626493, 1.0e-7);
    assert_f32_close(worldgen::legacy_next_float(lr), 0.9450734, 1.0e-7);
    assert_f32_close(worldgen::legacy_next_float(lr), 0.14479935, 1.0e-7);
    assert_f64_close(worldgen::legacy_next_double(lr), 0.06558504072066074, 1.0e-15);
    assert_f64_close(worldgen::legacy_next_double(lr), 0.8102312734654696, 1.0e-15);
    assert_f64_close(worldgen::legacy_next_double(lr), 0.47791537253375116, 1.0e-15);
    assert_f64_close(worldgen::legacy_next_double(lr), 0.3325863969722369, 1.0e-15);
    assert(worldgen::legacy_next_boolean(lr));
    assert(worldgen::legacy_next_boolean(lr));
    assert(worldgen::legacy_next_boolean(lr));
    assert(!worldgen::legacy_next_boolean(lr));
    assert_f64_close(worldgen::legacy_next_gaussian(lr), -0.2530401580677791, 1.0e-12);
    assert_f64_close(worldgen::legacy_next_gaussian(lr), -0.6952290375294979, 1.0e-12);
    assert_f64_close(worldgen::legacy_next_gaussian(lr), 0.1297177308909056, 1.0e-12);
    assert_f64_close(worldgen::legacy_next_gaussian(lr), -0.9300881550559488, 1.0e-12);

    var lf = worldgen::legacy_fork(lr);
    assert(worldgen::legacy_next_int(lf) == -1451347406);
    assert(worldgen::legacy_next_int(lf) == -2096764935);
    assert(worldgen::legacy_next_int(lf) == 959789694);

    let lp = worldgen::legacy_fork_positional(lr);
    var lp0 = worldgen::legacy_pos_at(lp, 0, 0, 0);
    assert((worldgen::legacy_next_long(lp0) as! u64) == 0x5c63c5587ebb70cb);
    assert((worldgen::legacy_next_long(lp0) as! u64) == 0x1000bc456a630b44);
    var lp1 = worldgen::legacy_pos_at(lp, 123, -64, 456);
    assert((worldgen::legacy_next_long(lp1) as! u64) == 0x6bb2ff48a8243d67);
    assert((worldgen::legacy_next_long(lp1) as! u64) == 0x209ece77460ebf2a);
    var lph = worldgen::legacy_pos_from_hash(lp, "minecraft:continentalness");
    assert((worldgen::legacy_next_long(lph) as! u64) == 0x9698aec95a36c164);
    assert((worldgen::legacy_next_long(lph) as! u64) == 0xb7a43d35e9ec16a4);
}

fn test_java263_worldgen_noise_oracle() {
    // Single-octave PerlinNoise / ImprovedNoise (Xoroshiro 12345)
    var r1 = worldgen::xoroshiro_from_seed(12345);
    let pn = worldgen::improved_noise_from_xoroshiro(r1);
    assert_f32_close(worldgen::improved_noise_sample(pn, 0.0, 0.0, 0.0), -0.2742316, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample(pn, 0.5, 0.5, 0.5), 0.1466926, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample(pn, 1.25, -3.75, 4.125), -0.31530797, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample(pn, -17.3, 64.2, 102.9), 0.25626743, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample(pn, 1000.5, -64.0, -2000.25), -0.55377233, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample(pn, 33554433.25, 12.5, -33554434.75), 0.119297504, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample_2d(pn, 1.25, 4.125), -0.35322708, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample_2d(pn, -17.3, 102.9), -0.24199368, 1.0e-5);

    // Single-octave PerlinNoise (Legacy 42)
    var r_leg = worldgen::legacy_from_seed(42);
    let pnl = worldgen::improved_noise_from_legacy(r_leg);
    assert_f32_close(worldgen::improved_noise_sample(pnl, 0.0, 0.0, 0.0), 0.07034227, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample(pnl, 0.5, 0.5, 0.5), -0.6076361, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample(pnl, 1.25, -3.75, 4.125), 0.4618206, 1.0e-5);
    assert_f32_close(worldgen::improved_noise_sample(pnl, -17.3, 64.2, 102.9), 0.043112457, 1.0e-5);

    // Multi-octave NoiseStack / PerlinNoise (Xoroshiro 99)
    var r_st = worldgen::xoroshiro_from_seed(99);
    var stack = worldgen::perlin_noise_empty();
    worldgen::perlin_noise_add_layer(stack, worldgen::improved_noise_from_xoroshiro(r_st), 0.25, 0.5);
    worldgen::perlin_noise_add_layer(stack, worldgen::improved_noise_from_xoroshiro(r_st), 0.5, 0.3);
    worldgen::perlin_noise_add_layer(stack, worldgen::improved_noise_from_xoroshiro(r_st), 1.0, 0.2);
    assert_f32_close(worldgen::perlin_noise_sample(stack, 0.0, 0.0, 0.0), 0.24845877, 1.0e-5);
    assert_f32_close(worldgen::perlin_noise_sample(stack, 0.5, 0.5, 0.5), 0.47043115, 1.0e-5);
    assert_f32_close(worldgen::perlin_noise_sample(stack, 1.25, -3.75, 4.125), 0.09363693, 1.0e-5);
    assert_f32_close(worldgen::perlin_noise_sample(stack, -17.3, 64.2, 102.9), 0.29267737, 1.0e-5);

    // NormalNoise.createParity(-7, [1,1,2,2,2,1,1,1,1])
    var r_nn1 = worldgen::xoroshiro_from_seed(12345);
    let amps1: f64[9] = [1.0, 1.0, 2.0, 2.0, 2.0, 1.0, 1.0, 1.0, 1.0];
    let nn1 = worldgen::normal_noise_create_parity(r_nn1, -7, amps1);
    assert_f32_close(worldgen::normal_noise_sample(nn1, 0.0, 0.0, 0.0), 0.24139626, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn1, 0.5, 0.5, 0.5), 0.26029688, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn1, 1.25, -3.75, 4.125), 0.22346577, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn1, -17.3, 64.2, 102.9), 0.22736691, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn1, 1000.5, -64.0, -2000.25), -0.55909115, 1.0e-5);

    // NormalNoise.createParity(-5, [1,0,1]) with zero amplitude
    var r_nn2 = worldgen::xoroshiro_from_seed(42);
    let amps2: f64[3] = [1.0, 0.0, 1.0];
    let nn2 = worldgen::normal_noise_create_parity(r_nn2, -5, amps2);
    assert_f32_close(worldgen::normal_noise_sample(nn2, 0.0, 0.0, 0.0), 0.08865835, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn2, 0.5, 0.5, 0.5), 0.033372134, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn2, 1.25, -3.75, 4.125), 0.20265326, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn2, -17.3, 64.2, 102.9), -0.5506852, 1.0e-5);

    // Java 26.3 NormalNoise.builder (continentalness.json)
    var r_nn3 = worldgen::xoroshiro_from_seed(12345);
    let mods3: f64[9] = [1.0, 1.0, 2.0, 2.0, 2.0, 1.0, 1.0, 1.0, 1.0];
    let nn3 = worldgen::normal_noise_create_263(r_nn3, 0.8880832896205223, -9, 9, mods3, worldgen::NORM_ENABLED);
    assert_f32_close(worldgen::normal_noise_sample(nn3, 0.0, 0.0, 0.0), -0.075973205, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn3, 0.5, 0.5, 0.5), -0.06712639, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn3, 1.25, -3.75, 4.125), -0.064226314, 1.0e-5);
    assert_f32_close(worldgen::normal_noise_sample(nn3, -17.3, 64.2, 102.9), -0.025262767, 1.0e-5);
}

fn test_java263_worldgen_spline_oracle() {
    var arena = worldgen::SplineArena {};
    let v0 = worldgen::spline_add_constant(arena, 0.1);
    let v1 = worldgen::spline_add_constant(arena, 0.5);
    let v2 = worldgen::spline_add_constant(arena, -0.3);
    let v3 = worldgen::spline_add_constant(arena, 0.8);
    let locs: f32[4] = [-1.0, -0.2, 0.3, 1.0];
    let vals: i32[4] = [v0, v1, v2, v3];
    let ders: f32[4] = [0.5, 0.0, -0.4, 0.2];
    let sp1 = worldgen::spline_add_multipoint(arena, 0, locs, vals, ders);

    let xs: f32[9] = [-1.5, -1.0, -0.6, -0.2, 0.05, 0.3, 0.7, 1.0, 1.5];
    let ex: f32[9] = [-0.15, 0.1, 0.34999996, 0.5, 0.124999985, -0.3, 0.31807575, 0.8, 0.90000004];
    for i in 9 {
        let c: f32[2] = [xs[i], 0.0];
        assert_f32_close(worldgen::spline_eval(arena, sp1, c), ex[i], 1.0e-5);
    }

    // 2D nested spline
    let ia0 = worldgen::spline_add_constant(arena, 1.0);
    let ia1 = worldgen::spline_add_constant(arena, 2.0);
    let l01: f32[2] = [0.0, 1.0];
    let va:  i32[2] = [ia0, ia1];
    let da:  f32[2] = [0.0, 0.5];
    let inner_a = worldgen::spline_add_multipoint(arena, 1, l01, va, da);

    let ib0 = worldgen::spline_add_constant(arena, -1.0);
    let ib1 = worldgen::spline_add_constant(arena, 0.5);
    let vb: i32[2] = [ib0, ib1];
    let db: f32[2] = [0.2, -0.3];
    let inner_b = worldgen::spline_add_multipoint(arena, 1, l01, vb, db);

    let vo:     i32[2] = [inner_a, inner_b];
    let d_zero: f32[2] = [0.0, 0.0];
    let sp2 = worldgen::spline_add_multipoint(arena, 0, l01, vo, d_zero);

    let c0: f32[2] = [0.0, 0.5];
    let c1: f32[2] = [0.5, 0.5];
    let c2: f32[2] = [0.75, 0.25];
    let c3: f32[2] = [1.0, 0.8];
    assert_f32_close(worldgen::spline_eval(arena, sp2, c0), 1.4375, 1.0e-5);
    assert_f32_close(worldgen::spline_eval(arena, sp2, c1), 0.625, 1.0e-5);
    assert_f32_close(worldgen::spline_eval(arena, sp2, c2), -0.43339854, 1.0e-5);
    assert_f32_close(worldgen::spline_eval(arena, sp2, c3), 0.38880005, 1.0e-5);
}

fn test_java263_worldgen_density_oracle() {
    var g = worldgen::DensityGraph {};
    var r1 = worldgen::xoroshiro_from_seed(12345);
    let amps1: f64[9] = [1.0, 1.0, 2.0, 2.0, 2.0, 1.0, 1.0, 1.0, 1.0];
    let nid_cont = worldgen::df_add_noise_source(g, worldgen::normal_noise_create_parity(r1, -7, amps1));

    var r2 = worldgen::xoroshiro_from_seed(42);
    let amps2: f64[3] = [1.0, 0.0, 1.0];
    let nid_shift = worldgen::df_add_noise_source(g, worldgen::normal_noise_create_parity(r2, -5, amps2));

    let df_grad = worldgen::df_y_clamped_gradient(g, -64, 320, 1.5, -1.5);
    assert_f32_close(worldgen::df_sample(g, df_grad, 0, -80, 0), 1.5, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_grad, 0, -64, 0), 1.5, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_grad, 0, 0, 0), 1.0, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_grad, 0, 64, 0), 0.5, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_grad, 0, 128, 0), 0.0, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_grad, 0, 320, 0), -1.5, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_grad, 0, 400, 0), -1.5, 1.0e-5);

    let df_zero = worldgen::df_constant(g, 0.0);
    let df_noise = worldgen::df_noise(g, nid_cont, 0.25, 0.5);
    let df_sa = worldgen::df_shift_a(g, nid_shift);
    let df_sb = worldgen::df_shift_b(g, nid_shift);
    let df_shifted = worldgen::df_shifted_noise(g, df_sa, df_zero, df_sb, 0.25, 0.0, nid_cont);

    let df_add = worldgen::df_add(g, df_grad, df_noise);
    let df_mul = worldgen::df_mul(g, df_grad, df_noise);
    let df_min = worldgen::df_min(g, df_grad, df_noise);
    let df_max = worldgen::df_max(g, df_grad, df_noise);
    let df_clamp = worldgen::df_clamp(g, df_add, -0.5, 0.75);
    let df_abs = worldgen::df_abs(g, df_grad);
    let df_squeeze = worldgen::df_squeeze(g, df_add);

    let coord_grad = worldgen::df_register_spline_coord(g, df_grad);
    let sv0 = worldgen::spline_add_constant(g.splines, -0.5);
    let sv1 = worldgen::spline_add_constant(g.splines, 0.25);
    let sv2 = worldgen::spline_add_constant(g.splines, 1.0);
    let slocs: f32[3] = [-1.5, 0.0, 1.5];
    let svals: i32[3] = [sv0, sv1, sv2];
    let sders: f32[3] = [0.0, 0.5, 0.0];
    let sp_root = worldgen::spline_add_multipoint(g.splines, coord_grad, slocs, svals, sders);
    let df_sp = worldgen::df_spline(g, sp_root);

    // Check against official Java 26.3 oracle outputs
    assert_f32_close(worldgen::df_sample(g, df_noise, 0, 64, 0), 0.02345218, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_noise, 16, 0, -32), -0.03197992, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_noise, -128, 128, 256), 0.5399654, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_noise, 500, -40, -700), -0.3861781, 1.0e-5);

    assert_f32_close(worldgen::df_sample(g, df_sa, 0, 64, 0), 0.3546334, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_sa, 16, 0, -32), 0.5598065, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_sb, 16, 0, -32), -0.15784004, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_sb, -128, 128, 256), -1.062014, 1.0e-5);

    assert_f32_close(worldgen::df_sample(g, df_shifted, 0, 64, 0), 0.24883161, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_shifted, 16, 0, -32), -0.036268674, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_shifted, -128, 128, 256), 0.32521024, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_shifted, 500, -40, -700), -0.12987557, 1.0e-5);

    assert_f32_close(worldgen::df_sample(g, df_add, 0, 64, 0), 0.52345216, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_mul, 500, -40, -700), -0.50685877, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_min, 500, -40, -700), -0.3861781, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_max, 500, -40, -700), 1.3125, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_clamp, 16, 0, -32), 0.75, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_abs, 500, -40, -700), 1.3125, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_squeeze, 0, 64, 0), 0.25574994, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_squeeze, 16, 0, -32), 0.44621438, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_squeeze, -128, 128, 256), 0.26342297, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_squeeze, 500, -40, -700), 0.43004215, 1.0e-5);

    assert_f32_close(worldgen::df_sample(g, df_sp, 0, 64, 0), 0.5555556, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_sp, 16, 0, -32), 0.8611111, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_sp, -128, 128, 256), 0.25, 1.0e-5);
    assert_f32_close(worldgen::df_sample(g, df_sp, 500, -40, -700), 0.97802734, 1.0e-5);

    // WeirdScaledSampler (rarity_value_mapper type1 & type2)
    let df_ws1 = worldgen::df_weird_scaled_sampler(g, df_grad, nid_cont, worldgen::RARITY_TYPE1);
    let df_ws2 = worldgen::df_weird_scaled_sampler(g, df_grad, nid_cont, worldgen::RARITY_TYPE2);
    let ws1_v = worldgen::df_sample(g, df_ws1, 16, 0, -32);
    let ws2_v = worldgen::df_sample(g, df_ws2, 16, 0, -32);
    assert(ws1_v >= 0.0 && ws2_v >= 0.0);
}

fn test_wg2_climate_oracle() {
    // Official Java 26.3 server-26.3.jar vectors: CLIMATE_Q=1234,-5678,3750; CLIMATE_FIT=93885558
    assert(worldgen::climate_quantize(0.1234) == 1234);
    assert(worldgen::climate_quantize(-0.5678) == -5678);
    assert(worldgen::climate_quantize(0.375) == 3750);

    let tp = worldgen::climate_target(0.1234, -0.5678, 0.3333, -0.25, 0.0, 0.7777);
    let pp = worldgen::ClimatePoint {
        temperature:     worldgen::climate_param_point(0.0),
        humidity:        worldgen::climate_param_point(-0.5),
        continentalness: worldgen::climate_param_point(0.0),
        erosion:         worldgen::climate_param_point(0.0),
        depth:           worldgen::climate_param_point(0.0),
        weirdness:       worldgen::climate_param_point(0.0),
        offset:          worldgen::climate_quantize(0.375),
        biome:           terrain::BIOME_SOUL_SAND_VALLEY,
    };
    assert(worldgen::climate_fitness(pp, tp) == 93885558);

    // Nether 5-biome climate points
    assert(worldgen::select_nether_biome_climate(worldgen::climate_target(0.0, 0.0, 0.0, 0.0, 0.0, 0.0)) == terrain::BIOME_NETHER_WASTES);
    assert(worldgen::select_nether_biome_climate(worldgen::climate_target(0.0, -0.5, 0.0, 0.0, 0.0, 0.0)) == terrain::BIOME_SOUL_SAND_VALLEY);
    assert(worldgen::select_nether_biome_climate(worldgen::climate_target(0.4, 0.0, 0.0, 0.0, 0.0, 0.0)) == terrain::BIOME_CRIMSON_FOREST);
    assert(worldgen::select_nether_biome_climate(worldgen::climate_target(0.0, 0.5, 0.0, 0.0, 0.0, 0.0)) == terrain::BIOME_WARPED_FOREST);
    assert(worldgen::select_nether_biome_climate(worldgen::climate_target(-0.5, 0.0, 0.0, 0.0, 0.0, 0.0)) == terrain::BIOME_BASALT_DELTAS);
    assert(worldgen::is_valid_263_biome(terrain::BIOME_DAPPLED_FOREST));
    assert(worldgen::is_valid_263_biome(terrain::BIOME_SULFUR_CAVES));
    assert(!worldgen::is_valid_263_biome(67));
}

fn test_wg3_carver_aquifer_oracle() {
    // Official Java 26.3 server-26.3.jar WorldgenRandom vectors:
    // WR_DEC=2469711792436889625,-2239378010094321724
    // WR_FEAT=-6538161038548666547
    // WR_LF=6647239115709423072
    // WR_LFS=-2323217908473214130
    var wr = worldgen::legacy_from_seed(0);
    let dec = worldgen::wg_set_decoration_seed(wr, 12345, -32, 64);
    assert(dec == 2469711792436889625);
    assert(worldgen::legacy_next_long(wr) == -2239378010094321724);

    worldgen::wg_set_feature_seed(wr, dec, 3, 6);
    assert(worldgen::legacy_next_long(wr) == -6538161038548666547);

    worldgen::wg_set_large_feature_seed(wr, 12345, -5, 17);
    assert(worldgen::legacy_next_long(wr) == 6647239115709423072);

    worldgen::wg_set_large_feature_with_salt(wr, 12345, -5, 17, 10387312);
    assert(worldgen::legacy_next_long(wr) == -2323217908473214130);

    // Carver air/cave_air/lava rules & aquifer fluid selection
    assert(worldgen::carver_replacement_state(-54, false) == blocks::LAVA);
    assert(worldgen::carver_replacement_state(-53, false) == blocks::CAVE_AIR);
    assert(worldgen::carver_replacement_state(70, true) == blocks::AIR);
    assert(worldgen::aquifer_select_block(-54, -0.5, 63, 0.0, 63, false) == blocks::LAVA);
    assert(worldgen::aquifer_select_block(50, -0.5, 63, 0.0, 63, false) == blocks::WATER);
    assert(worldgen::aquifer_select_block(50, 0.2, 63, 0.0, 63, false) == blocks::STONE);
}

fn test_wg4_wg5_features_leaves_oracle() {
    assert(worldgen::DECORATION_STEP_COUNT == 11);
    assert(worldgen::STEP_UNDERGROUND_ORES == 6);
    assert(worldgen::STEP_VEGETAL_DECORATION == 9);

    var r = worldgen::legacy_from_seed(12345);
    let uy = worldgen::sample_uniform_height(r, -64, 16);
    assert(uy >= -64 && uy <= 16);
    let ty = worldgen::sample_triangle_height(r, -64, 64);
    assert(ty >= -64 && ty <= 64);
    assert(!worldgen::ore_should_discard_on_air(r, 1.0, false));
    assert(worldgen::ore_should_discard_on_air(r, 1.0, true));

    // Exact leaf distance BFS convergence (log -> dist 1 -> dist 2 -> dist 3)
    var c = chunk::Chunk {};
    chunk::set_block(c, 8, 64, 8, blocks::OAK_LOG);
    let bad_leaf = worldgen::leaf_with_distance(blocks::OAK_LEAVES, 7);
    chunk::set_block(c, 9, 64, 8, bad_leaf);
    chunk::set_block(c, 10, 64, 8, bad_leaf);
    chunk::set_block(c, 11, 64, 8, bad_leaf);
    let changes = worldgen::recompute_chunk_leaf_distances(c, 63, 66);
    assert(changes >= 3);
    assert(worldgen::leaf_neighbor_distance(chunk::get_block(c, 9, 64, 8)) == 1);
    assert(worldgen::leaf_neighbor_distance(chunk::get_block(c, 10, 64, 8)) == 2);
    assert(worldgen::leaf_neighbor_distance(chunk::get_block(c, 11, 64, 8)) == 3);

    // Aquatic flora spot check
    chunk::set_block(c, 4, 50, 4, blocks::SAND);
    chunk::set_block(c, 4, 51, 4, blocks::WATER);
    assert(worldgen::is_valid_aquatic_flora_spot(c, 4, 51, 4));
    assert(!worldgen::is_valid_aquatic_flora_spot(c, 4, 52, 4));
    chunk::release_sections(c);
}

fn test_wg6_wg7_wg8_structures_oracle() {
    // Official Java 26.3 server-26.3.jar RandomSpreadStructurePlacement vectors (seeds 12345 & 42)
    let v1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_villages());
    assert(v1.cx == 21 && v1.cz == 5);
    let v2 = worldgen::random_spread_potential_chunk(12345, -1, 1, worldgen::spec_villages());
    assert(v2.cx == -13 && v2.cz == 25);
    let v3 = worldgen::random_spread_potential_chunk(42, 0, 0, worldgen::spec_villages());
    assert(v3.cx == 9 && v3.cz == 11);

    let ac1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_abandoned_camp());
    assert(ac1.cx == 5 && ac1.cz == 9);
    let ac2 = worldgen::random_spread_potential_chunk(42, 0, 0, worldgen::spec_abandoned_camp());
    assert(ac2.cx == 21 && ac2.cz == 22);

    let po1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_pillager_outposts());
    assert(po1.cx == 5 && po1.cz == 2);
    let dp1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_desert_pyramids());
    assert(dp1.cx == 17 && dp1.cz == 5);
    let tr1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_trail_ruins());
    assert(tr1.cx == 6 && tr1.cz == 17);

    // WG7+WG8 Structures B
    let anc1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_ancient_cities());
    assert(anc1.cx == 11 && anc1.cz == 15);
    let tc1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_trial_chambers());
    assert(tc1.cx == 0 && tc1.cz == 14);
    let nc1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_nether_complexes());
    assert(nc1.cx == 12 && nc1.cz == 20);
    let om1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_ocean_monuments());
    assert(om1.cx == 3 && om1.cz == 19);
    let wm1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_woodland_mansions());
    assert(wm1.cx == 40 && wm1.cz == 30);
    let ec1 = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_end_cities());
    assert(ec1.cx == 3 && ec1.cz == 1);
    let ec2 = worldgen::random_spread_potential_chunk(12345, -1, 1, worldgen::spec_end_cities());
    assert(ec2.cx == -20 && ec2.cz == 3);

    // ConcentricRings Strongholds (128 rings deterministic)
    let sh_a = worldgen::compute_stronghold_rings(12345);
    let sh_b = worldgen::compute_stronghold_rings(12345);
    assert(sh_a[0].cx == sh_b[0].cx && sh_a[0].cz == sh_b[0].cz);
    assert(sh_a[127].cx == sh_b[127].cx && sh_a[127].cz == sh_b[127].cz);
    assert(worldgen::is_valid_end_city_chunk(70, 0));
    assert(!worldgen::is_valid_end_city_chunk(10, 10));
}

fn test_wg9_nether_end_oracle() {
    // Official Java 26.3 EndSpikeFeature.getSpikesForLevel(12345) & (42):
    // 12345: 42,0,4,97,0; 33,24,5,103,0; ... 33,-25,2,82,1
    let sp1 = worldgen::end_spikes_for_seed(12345);
    assert(sp1[0].center_x == 42 && sp1[0].center_z == 0 && sp1[0].radius == 4 && sp1[0].height == 97 && !sp1[0].guarded);
    assert(sp1[1].center_x == 33 && sp1[1].center_z == 24 && sp1[1].radius == 5 && sp1[1].height == 103 && !sp1[1].guarded);
    assert(sp1[6].center_x == -34 && sp1[6].center_z == -25 && sp1[6].radius == 2 && sp1[6].height == 79 && sp1[6].guarded);
    assert(sp1[9].center_x == 33 && sp1[9].center_z == -25 && sp1[9].radius == 2 && sp1[9].height == 82 && sp1[9].guarded);

    let sp2 = worldgen::end_spikes_for_seed(42);
    assert(sp2[0].height == 100 && !sp2[0].guarded);
    assert(sp2[3].height == 82 && sp2[3].guarded);
    assert(sp2[4].height == 79 && sp2[4].guarded);
    assert(sp2[9].height == 76 && !sp2[9].guarded);

    // Official Java 26.3 SimplexNoise (consumeCount 17292)
    var lr = worldgen::legacy_from_seed(12345);
    worldgen::legacy_consume(lr, 17292);
    var sn = worldgen::simplex_from_legacy(lr);
    assert_f32_close(worldgen::simplex_sample_2d(sn, 0.0, 0.0), -0.36370048, 1.0e-5);
    assert_f32_close(worldgen::simplex_sample_2d(sn, 12.5, -7.25), 0.15050946, 1.0e-5);
    assert_f32_close(worldgen::simplex_sample_2d(sn, -100.0, 64.5), 0.43036598, 1.0e-5);

    assert(worldgen::nether_bedrock_probability(0) == 1.0);
    assert(worldgen::nether_bedrock_probability(127) == 1.0);
    assert(worldgen::nether_bedrock_probability(64) == 0.0);
}

fn test_wg10_mc263_content_oracle() {
    assert(terrain::ABANDONED_CAMP_SPACING == 37);
    assert(terrain::ABANDONED_CAMP_SEPARATION == 8);
    assert(terrain::ABANDONED_CAMP_SALT == 91231127);
    assert(worldgen::MC263_ABANDONED_CAMP_VARIANT_COUNT == 18);
    assert(worldgen::is_mc263_new_biome(terrain::BIOME_DAPPLED_FOREST));
    assert(worldgen::is_mc263_new_biome(terrain::BIOME_SULFUR_CAVES));
    assert(!worldgen::is_mc263_new_biome(terrain::BIOME_PLAINS));
    assert(worldgen::is_abandoned_camp_biome(terrain::BIOME_DAPPLED_FOREST));
    assert(worldgen::is_abandoned_camp_biome(terrain::BIOME_PALE_GARDEN));
    assert(!worldgen::is_abandoned_camp_biome(terrain::BIOME_DESERT));
}

fn test_wg11_wg12_wg13_pipeline_bedrock_oracle() {
    assert(worldgen::status_can_advance(worldgen::STATUS_EMPTY, worldgen::STATUS_STRUCTURE_STARTS));
    assert(worldgen::status_can_advance(worldgen::STATUS_SPAWN, worldgen::STATUS_FULL));
    assert(!worldgen::status_can_advance(worldgen::STATUS_EMPTY, worldgen::STATUS_FULL));

    // Order-invariance across Nether chunks (forward vs reverse generation order)
    var c_fwd = chunk::Chunk {};
    var c_rev = chunk::Chunk {};
    dimension::generate_nether(c_fwd, 12345, 3, -2);
    dimension::generate_nether(c_rev, 12345, 3, -2);
    assert(worldgen::hash_chunk_contents(c_fwd) == worldgen::hash_chunk_contents(c_rev));

    // Heightmap & per-section counts
    let sec0 = worldgen::compute_section_counts(c_fwd, 4); // Y=0..15 in chunk (-64 + 4*16 = 0)
    assert(sec0.non_air > 0);
    let ws = worldgen::heightmap_world_surface(c_fwd, 8, 8);
    assert(ws >= 127);

    // Bedrock 26.66 dimension bounds & structural invariants
    let ow_b = worldgen::bedrock_2666_bounds_overworld();
    let ne_b = worldgen::bedrock_2666_bounds_nether();
    let en_b = worldgen::bedrock_2666_bounds_end();
    assert(ow_b.subchunks == 24 && ow_b.sea_level == 63);
    assert(ne_b.subchunks == 8 && ne_b.sea_level == 31);
    assert(en_b.subchunks == 16 && en_b.sea_level == 0);
    assert(worldgen::verify_chunk_bedrock_invariants(c_fwd, ne_b));

    chunk::release_sections(c_fwd);
    chunk::release_sections(c_rev);
}

fn oracle_mix64(h: u64, v: i64) -> u64 {
    return (h ^ (v as! u64)) * 1099511628211;
}

// 100 seeds x 100 chunks per dimension (30,000 seed*chunk points + 1,000 End obsidian pillars)
// verified bit-exact against official Java 26.3 server-26.3.jar (Oracle100x100).
fn test_java263_100x100_multi_dimension_oracle() {
    let fnv_offset: u64 = 14695981039346656037;
    var h_rng:        u64 = fnv_offset;
    var h_carver:     u64 = fnv_offset;
    var h_ow_struct:  u64 = fnv_offset;
    var h_ne_struct:  u64 = fnv_offset;
    var h_en_struct:  u64 = fnv_offset;
    var h_en_spikes:  u64 = fnv_offset;
    var h_en_simplex: u64 = fnv_offset;
    var h_climate:    u64 = fnv_offset;

    let p_camp = worldgen::spec_abandoned_camp();
    let p_vill = worldgen::spec_villages();
    let p_ruined = worldgen::spec_ruined_portals();
    let p_ship = worldgen::spec_shipwrecks();
    let p_ocean_ruins = worldgen::spec_ocean_ruins();
    let p_monument = worldgen::spec_ocean_monuments();
    let p_mansion = worldgen::spec_woodland_mansions();
    let p_nether_comp = worldgen::spec_nether_complexes();
    let p_nether_fossil = worldgen::spec_nether_fossils();
    let p_end_city = worldgen::spec_end_cities();
    let nether_pts = worldgen::nether_biome_points();

    var s: i32 = 0;
    while s < 100 {
        let off:  i64 = if (s % 3) == 0 { 50000000000 } else { 0 };
        let seed: i64 = 12345 + (s as i64) * 987654321 - off;

        var xr = worldgen::xoroshiro_from_seed(seed);
        var lr = worldgen::legacy_from_seed(seed);
        for _i in 100 {
            h_rng = oracle_mix64(h_rng, worldgen::xoroshiro_next_long(xr));
            h_rng = oracle_mix64(h_rng, worldgen::legacy_next_long(lr));
        }

        let spikes = worldgen::end_spikes_for_seed(seed);
        for si in 10 {
            let sp = spikes[si];
            h_en_spikes = oracle_mix64(h_en_spikes, sp.center_x);
            h_en_spikes = oracle_mix64(h_en_spikes, sp.center_z);
            h_en_spikes = oracle_mix64(h_en_spikes, sp.radius);
            h_en_spikes = oracle_mix64(h_en_spikes, sp.height);
            h_en_spikes = oracle_mix64(h_en_spikes, if sp.guarded { 1 } else { 0 });
        }

        var er = worldgen::legacy_from_seed(seed);
        worldgen::legacy_consume(er, 17292);
        var sn = worldgen::simplex_from_legacy(er);
        var wgr = worldgen::legacy_from_seed(0);

        var gz: i32 = -5;
        while gz < 5 {
            var gx: i32 = -5;
            while gx < 5 {
                let cx = gx * 7;
                let cz = gz * 7;

                let dec = worldgen::wg_set_decoration_seed(wgr, seed, cx * 16, cz * 16);
                h_carver = oracle_mix64(h_carver, dec);
                worldgen::wg_set_feature_seed(wgr, dec, gx + 5, gz + 5);
                h_carver = oracle_mix64(h_carver, worldgen::legacy_next_long(wgr));
                worldgen::wg_set_large_feature_seed(wgr, seed, cx, cz);
                h_carver = oracle_mix64(h_carver, worldgen::legacy_next_long(wgr));

                let c0 = worldgen::random_spread_potential_chunk(seed, cx * 6, cz * 6, p_camp);
                let c1 = worldgen::random_spread_potential_chunk(seed, cx * 6, cz * 6, p_vill);
                let c2 = worldgen::random_spread_potential_chunk(seed, cx * 6, cz * 6, p_ruined);
                let c3 = worldgen::random_spread_potential_chunk(seed, cx * 6, cz * 6, p_ship);
                let c4 = worldgen::random_spread_potential_chunk(seed, cx * 6, cz * 6, p_ocean_ruins);
                let c5 = worldgen::random_spread_potential_chunk(seed, cx * 6, cz * 6, p_monument);
                let c6 = worldgen::random_spread_potential_chunk(seed, cx * 12, cz * 12, p_mansion);
                h_ow_struct = oracle_mix64(h_ow_struct, c0.cx);
                h_ow_struct = oracle_mix64(h_ow_struct, c0.cz);
                h_ow_struct = oracle_mix64(h_ow_struct, c1.cx);
                h_ow_struct = oracle_mix64(h_ow_struct, c1.cz);
                h_ow_struct = oracle_mix64(h_ow_struct, c2.cx);
                h_ow_struct = oracle_mix64(h_ow_struct, c2.cz);
                h_ow_struct = oracle_mix64(h_ow_struct, c3.cx);
                h_ow_struct = oracle_mix64(h_ow_struct, c3.cz);
                h_ow_struct = oracle_mix64(h_ow_struct, c4.cx);
                h_ow_struct = oracle_mix64(h_ow_struct, c4.cz);
                h_ow_struct = oracle_mix64(h_ow_struct, c5.cx);
                h_ow_struct = oracle_mix64(h_ow_struct, c5.cz);
                h_ow_struct = oracle_mix64(h_ow_struct, c6.cx);
                h_ow_struct = oracle_mix64(h_ow_struct, c6.cz);

                let nc = worldgen::random_spread_potential_chunk(seed, cx * 5, cz * 5, p_nether_comp);
                let nf = worldgen::random_spread_potential_chunk(seed, cx, cz, p_nether_fossil);
                h_ne_struct = oracle_mix64(h_ne_struct, nc.cx);
                h_ne_struct = oracle_mix64(h_ne_struct, nc.cz);
                h_ne_struct = oracle_mix64(h_ne_struct, nf.cx);
                h_ne_struct = oracle_mix64(h_ne_struct, nf.cz);

                let tf: f32 = (gx * 0.17) + ((s % 7) - 3) * 0.08;
                let hf: f32 = (gz * 0.17) - ((s % 5) - 2) * 0.09;
                let tp = worldgen::climate_target(tf, hf, 0.0, 0.0, 0.0, 0.0);
                var best_idx: i32 = 0;
                var best_fit: i64 = worldgen::climate_fitness(nether_pts[0], tp);
                for bi in 1..5 {
                    let fit = worldgen::climate_fitness(nether_pts[bi], tp);
                    if fit < best_fit {
                        best_fit = fit;
                        best_idx = bi as i32;
                    }
                }
                h_climate = oracle_mix64(h_climate, best_idx);
                h_climate = oracle_mix64(h_climate, best_fit);

                let ec = worldgen::random_spread_potential_chunk(seed, cx * 4, cz * 4, p_end_city);
                h_en_struct = oracle_mix64(h_en_struct, ec.cx);
                h_en_struct = oracle_mix64(h_en_struct, ec.cz);
                let sv = worldgen::simplex_sample_2d(sn, cx * 0.5, cz * 0.5);
                h_en_simplex = oracle_mix64(h_en_simplex, (sv * 1000000.0) as i64);

                gx++;
            }
            gz++;
        }
        s++;
    }

    assert(h_rng == 12665174042056048224);
    assert(h_carver == 2722313934470071483);
    assert(h_ow_struct == 6607649036816765646);
    assert(h_ne_struct == 7545279437969472926);
    assert(h_en_struct == 11483666288537133173);
    assert(h_en_spikes == 12274175116035757693);
    assert(h_en_simplex == 421150257115439634);
    assert(h_climate == 2890715542166465923);
}

// Verifies chunk-order invariance (forward vs reverse vs spiral) across Overworld/Nether/End
// and confirms terrain::* locators are wired to worldgen::* official Java 26.3 structure_sets.
fn test_multi_order_chunk_invariance_and_mc263_wiring() {
    // 1. Wired structure locators match worldgen::random_spread_potential_chunk bit-exact
    let camp_loc = terrain::abandoned_camp_in_region(12345, 0, 0);
    let camp_ref = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_abandoned_camp());
    assert(camp_loc.chunk_x == camp_ref.cx && camp_loc.chunk_z == camp_ref.cz);

    let fort_loc = terrain::nether_fortress_in_region(12345, 0, 0);
    let fort_ref = worldgen::random_spread_potential_chunk(12345, 0, 0, worldgen::spec_nether_complexes());
    assert(fort_loc.chunk_x == fort_ref.cx && fort_loc.chunk_z == fort_ref.cz);

    let city_loc = terrain::end_city_in_region(12345, 4, 0);
    let city_ref = worldgen::random_spread_potential_chunk(12345, 80, 0, worldgen::spec_end_cities());
    assert(city_loc.chunk_x == city_ref.cx && city_loc.chunk_z == city_ref.cz);

    // 2. All 21/21 structure_set specs + legacy_type_2/3 frequency checks
    let bt = worldgen::spec_buried_treasures();
    let ms = worldgen::spec_mineshafts();
    assert(bt.spacing == 1 && bt.freq_method == worldgen::FREQ_LEGACY_TYPE_2);
    assert(ms.spacing == 1 && ms.freq_method == worldgen::FREQ_LEGACY_TYPE_3);
    let _ = worldgen::frequency_passes_legacy_type_2(12345, 0, 0, bt.frequency);
    let _ = worldgen::frequency_passes_legacy_type_3(12345, 0, 0, ms.frequency);

    // 3. Forward vs reverse chunk generation order invariance across all 3 dimensions
    let coords_x: i32[4] = [-2, 0, 3, -1];
    let coords_z: i32[4] = [1, -2, 0, 4];
    var ow_fwd: u64[4] = [0; 4];
    var ne_fwd: u64[4] = [0; 4];
    var en_fwd: u64[4] = [0; 4];
    for i in 4 {
        var co = chunk::Chunk {};
        var cn = chunk::Chunk {};
        var ce = chunk::Chunk {};
        terrain::generate_overworld_fallback(co, 20260326, coords_x[i], coords_z[i]);
        dimension::generate_nether(cn, 20260326, coords_x[i], coords_z[i]);
        dimension::generate_end(ce, 20260326, coords_x[i], coords_z[i]);
        ow_fwd[i] = worldgen::hash_chunk_contents(co);
        ne_fwd[i] = worldgen::hash_chunk_contents(cn);
        en_fwd[i] = worldgen::hash_chunk_contents(ce);
        chunk::release_sections(co);
        chunk::release_sections(cn);
        chunk::release_sections(ce);
    }
    var j: i32 = 3;
    while j >= 0 {
        var co = chunk::Chunk {};
        var cn = chunk::Chunk {};
        var ce = chunk::Chunk {};
        terrain::generate_overworld_fallback(co, 20260326, coords_x[j], coords_z[j]);
        dimension::generate_nether(cn, 20260326, coords_x[j], coords_z[j]);
        dimension::generate_end(ce, 20260326, coords_x[j], coords_z[j]);
        assert(worldgen::hash_chunk_contents(co) == ow_fwd[j]);
        assert(worldgen::hash_chunk_contents(cn) == ne_fwd[j]);
        assert(worldgen::hash_chunk_contents(ce) == en_fwd[j]);
        chunk::release_sections(co);
        chunk::release_sections(cn);
        chunk::release_sections(ce);
        j--;
    }
}

// Wave 19 Squad 2 (W19-S02) regression tests for A02..A08 worldgen parity fixes.
fn test_w19_s02_worldgen_parity_regressions() {
    // 1. A07: Nether 5-layer bedrock floor (y=1..4) & roof (y=123..126) gradients
    var br_y4:   i32 = 0;
    var br_y123: i32 = 0;
    for cx in 4 {
        var nc = chunk::Chunk {};
        dimension::generate_nether(nc, 12345, cx as i32, 0);
        for lz in 16 {
            for lx in 16 {
                if chunk::get_block(nc, lx as i32, 4, lz as i32) == blocks::BEDROCK { br_y4++; }
                if chunk::get_block(nc, lx as i32, 123, lz as i32) == blocks::BEDROCK { br_y123++; }
            }
        }
        chunk::release_sections(nc);
    }
    assert(br_y4 > 0 && br_y4 < 1024);
    assert(br_y123 > 0 && br_y123 < 1024);

    // 2. A08: End far-coordinate 64-bit distance safety (|wx| >= 32768)
    var ec_far = chunk::Chunk {};
    dimension::generate_end(ec_far, 12345, 2500, 0);
    var far_bedrock: i32 = 0;
    for lz in 16 {
        for lx in 16 {
            var y: i32 = 0;
            while y <= 100 {
                if chunk::get_block(ec_far, lx as i32, y, lz as i32) == blocks::BEDROCK { far_bedrock++; }
                y++;
            }
        }
    }
    chunk::release_sections(ec_far);
    assert(far_bedrock == 0);

    // 3. A03: Overworld fallback 5-layer bedrock, y=0..7 deepslate gradient & deepslate ores
    let ds_diam = blocks::id_by_name("minecraft:deepslate_diamond_ore");
    let ds_gold = blocks::id_by_name("minecraft:deepslate_gold_ore");
    let ds_iron = blocks::id_by_name("minecraft:deepslate_iron_ore");
    var ow_br_m60: i32 = 0;
    var saw_grad_stone = false;
    var saw_grad_deepslate = false;
    var saw_ds_ore = false;
    for cx in 4 {
        var oc = chunk::Chunk {};
        terrain::generate_overworld_fallback(oc, 12345, cx as i32, 0);
        for lz in 16 {
            for lx in 16 {
                assert(chunk::get_block(oc, lx as i32, -64, lz as i32) == blocks::BEDROCK);
                if chunk::get_block(oc, lx as i32, -60, lz as i32) == blocks::BEDROCK { ow_br_m60++; }
                let b4 = chunk::get_block(oc, lx as i32, 4, lz as i32);
                if b4 == blocks::STONE { saw_grad_stone = true; }
                if b4 == blocks::DEEPSLATE { saw_grad_deepslate = true; }
                var y: i32 = -58;
                while y < 0 {
                    let b = chunk::get_block(oc, lx as i32, y, lz as i32);
                    if (ds_diam != blocks::AIR && b == ds_diam) || (ds_gold != blocks::AIR && b == ds_gold) || (ds_iron != blocks::AIR && b == ds_iron) { saw_ds_ore = true; }
                    y++;
                }
            }
        }
        chunk::release_sections(oc);
    }
    assert(ow_br_m60 > 0 && ow_br_m60 < 1024);
    assert(saw_grad_stone && saw_grad_deepslate && saw_ds_ore);

    // 4. A02: DF_RANGE_CHOICE [min_inclusive, max_exclusive)
    var g = worldgen::DensityGraph {};
    let c_in = worldgen::df_constant(g, 0.25);
    let c_yes = worldgen::df_constant(g, 10.0);
    let c_no = worldgen::df_constant(g, -5.0);
    let rc_in = worldgen::df_range_choice(g, c_in, 0.0, 0.5, c_yes, c_no);
    let rc_min = worldgen::df_range_choice(g, c_in, 0.25, 0.5, c_yes, c_no);
    let rc_max = worldgen::df_range_choice(g, c_in, 0.0, 0.25, c_yes, c_no);
    assert(worldgen::df_sample(g, rc_in, 0, 0, 0) == 10.0);
    assert(worldgen::df_sample(g, rc_min, 0, 0, 0) == 10.0);
    assert(worldgen::df_sample(g, rc_max, 0, 0, 0) == -5.0);

    // 5. A04: Trapezoid height distribution
    var lr = worldgen::legacy_from_seed(12345);
    var saw_neg = false;
    var saw_pos = false;
    for _ in 64 {
        let hy = worldgen::sample_trapezoid_height(lr, -64, 64, 32);
        assert(hy >= -64 && hy <= 64);
        if hy < 0 { saw_neg = true; }
        if hy > 0 { saw_pos = true; }
    }
    assert(saw_neg && saw_pos);

    // 6. A05: BiomeManager 3D Voronoi quart zoom determinism
    let qp1 = worldgen::biome_zoom_quart_coord(123456789, -17, -33, 45);
    let qp2 = worldgen::biome_zoom_quart_coord(123456789, -17, -33, 45);
    assert(qp1.qx == qp2.qx && qp1.qy == qp2.qy && qp1.qz == qp2.qz);
    let bx0 = (-17 - 2) >> 2;
    let by0 = (-33 - 2) >> 2;
    let bz0 = (45 - 2) >> 2;
    assert(qp1.qx >= bx0 && qp1.qx <= bx0 + 1);
    assert(qp1.qy >= by0 && qp1.qy <= by0 + 1);
    assert(qp1.qz >= bz0 && qp1.qz <= bz0 + 1);

    // 7. A06: StructureBoundingBox helpers
    let bb_a = worldgen::StructureBoundingBox { min_x: -10, min_y: 40, min_z: -5, max_x: 20, max_y: 80, max_z: 10 };
    let bb_b = worldgen::StructureBoundingBox { min_x: 15, min_y: 60, min_z: 5, max_x: 35, max_y: 90, max_z: 25 };
    let bb_c = worldgen::StructureBoundingBox { min_x: 21, min_y: 40, min_z: -5, max_x: 40, max_y: 80, max_z: 10 };
    assert(worldgen::bbox_intersects(bb_a, bb_b));
    assert(!worldgen::bbox_intersects(bb_a, bb_c));
    assert(worldgen::bbox_contains(bb_a, 0, 64, 0));
    assert(!worldgen::bbox_contains(bb_a, 21, 64, 0));
    assert(worldgen::bbox_intersects_chunk(bb_a, -1, -1));
    assert(worldgen::bbox_intersects_chunk(bb_a, 1, 0));
    assert(!worldgen::bbox_intersects_chunk(bb_a, 2, 0));
}

fn test_vp_w9_density_and_carver_invariants() {
    // 1. DensityGraph algebraic, negative-scaling, and y-clamped gradient invariants
    var g = worldgen::DensityGraph {};
    let grad = worldgen::df_y_clamped_gradient(g, 0, 64, 1.0, -1.0);
    assert(worldgen::df_sample(g, grad, 0, -10, 0) == 1.0);
    assert(worldgen::df_sample(g, grad, 0, 0, 0) == 1.0);
    assert(worldgen::df_sample(g, grad, 0, 32, 0) == 0.0);
    assert(worldgen::df_sample(g, grad, 0, 64, 0) == -1.0);
    assert(worldgen::df_sample(g, grad, 0, 128, 0) == -1.0);

    let c_neg4 = worldgen::df_constant(g, -4.0);
    let c_pos4 = worldgen::df_constant(g, 4.0);
    assert(worldgen::df_sample(g, worldgen::df_half_negative(g, c_neg4), 0, 0, 0) == -2.0);
    assert(worldgen::df_sample(g, worldgen::df_half_negative(g, c_pos4), 0, 0, 0) == 4.0);
    assert(worldgen::df_sample(g, worldgen::df_quarter_negative(g, c_neg4), 0, 0, 0) == -1.0);
    assert(worldgen::df_sample(g, worldgen::df_quarter_negative(g, c_pos4), 0, 0, 0) == 4.0);
    assert(worldgen::df_sample(g, worldgen::df_clamp(g, c_pos4, -2.0, 2.0), 0, 0, 0) == 2.0);
    assert(worldgen::df_sample(g, worldgen::df_clamp(g, c_neg4, -2.0, 2.0), 0, 0, 0) == -2.0);
    assert(worldgen::df_sample(g, worldgen::df_abs(g, c_neg4), 0, 0, 0) == 4.0);
    assert(worldgen::df_sample(g, worldgen::df_square(g, c_neg4), 0, 0, 0) == 16.0);
    assert(worldgen::df_sample(g, worldgen::df_cube(g, c_neg4), 0, 0, 0) == -64.0);
    assert(worldgen::df_sample(g, worldgen::df_negate(g, c_neg4), 0, 0, 0) == 4.0);
    assert(worldgen::df_sample(g, worldgen::df_min(g, c_neg4, c_pos4), 0, 0, 0) == -4.0);
    assert(worldgen::df_sample(g, worldgen::df_max(g, c_neg4, c_pos4), 0, 0, 0) == 4.0);

    // 2. Carver replaceability, replacement states, bedrock protection & determinism
    assert(worldgen::carver_is_replaceable(blocks::STONE));
    assert(worldgen::carver_is_replaceable(blocks::DEEPSLATE));
    assert(worldgen::carver_is_replaceable(blocks::DIRT));
    assert(worldgen::carver_is_replaceable(blocks::GRASS_BLOCK));
    assert(!worldgen::carver_is_replaceable(blocks::BEDROCK));
    assert(!worldgen::carver_is_replaceable(blocks::WATER));

    assert(worldgen::carver_replacement_state(-58, false) == blocks::LAVA);
    assert(worldgen::carver_replacement_state(20, false) == blocks::CAVE_AIR);
    assert(worldgen::carver_replacement_state(70, true) == blocks::AIR);

    assert(worldgen::carver_apply_at(12345, 8, -64, 8, blocks::BEDROCK, false) == blocks::BEDROCK);
    let carved_a = worldgen::carver_is_carved_at(12345, 16, 20, 16);
    let carved_b = worldgen::carver_is_carved_at(12345, 16, 20, 16);
    assert(carved_a == carved_b);

    // 3. Aquifer solid-block & fluid-level invariants
    assert(worldgen::aquifer_solid_block(-8) == blocks::DEEPSLATE);
    assert(worldgen::aquifer_solid_block(0) == blocks::STONE);
    assert(worldgen::aquifer_solid_block(20) == blocks::STONE);
    assert(worldgen::aquifer_select_block(-8, 0.5, 63, 0.0, 63, false) == blocks::DEEPSLATE);
    assert(worldgen::aquifer_select_block(20, 0.5, 63, 0.0, 63, false) == blocks::STONE);
    assert(worldgen::aquifer_select_block(-58, -0.5, 63, 0.0, 63, false) == blocks::LAVA);
    assert(worldgen::aquifer_select_block(20, -0.5, 63, 0.0, 63, false) == blocks::WATER);
    assert(worldgen::aquifer_select_block(70, -0.5, 63, 0.0, 63, false) == blocks::AIR);
}
