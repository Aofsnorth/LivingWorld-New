// W13-BL01 unit tests & deterministic proxy metrics for chunk heightmap caching.
import std;
import lw from "../src";
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.dimension;

fn ref_world_surface(c: chunk::Chunk&, lx: i32, lz: i32) -> i16 {
    var y = chunk::MAX_Y;
    while y >= chunk::MIN_Y {
        let st = chunk::get_block(c, lx, y, lz);
        if !blocks::is_air_like(st) {
            return y as i16;
        }
        y--;
    }
    return chunk::MIN_Y as i16;
}

fn ref_motion_blocking(c: chunk::Chunk&, lx: i32, lz: i32) -> i16 {
    var y = chunk::MAX_Y;
    while y >= chunk::MIN_Y {
        let st = chunk::get_block(c, lx, y, lz);
        if blocks::is_solid(st) || blocks::is_fluid(st) {
            return y as i16;
        }
        y--;
    }
    return chunk::MIN_Y as i16;
}

fn assert_exact_heightmap_parity(c: chunk::Chunk&) {
    for lz in 16 {
        for lx in 16 {
            let hidx = lz * 16 + lx;
            let exp_ws = ref_world_surface(c, lx as i32, lz as i32);
            let exp_mb = ref_motion_blocking(c, lx as i32, lz as i32);
            assert(c.heightmap[hidx] == exp_ws);
            assert(c.motion_blocking[hidx] == exp_mb);
        }
    }
}

fn main() {
    print("=== W13-BL01 Chunk Heightmap Caching Tests ===");

    // 1. Clean-chunk O(1) short-circuit after terrain generation
    var sf = chunk::Chunk {};
    terrain::generate_superflat(sf, 0, 0);
    assert(!chunk::is_heightmap_dirty(sf));
    assert_exact_heightmap_parity(sf);
    let clean_cols, clean_reads = chunk::recompute_heightmap_counted(sf);
    assert(clean_cols == 0 && clean_reads == 0);

    // 2. Single-column dirty tracking via set_block_idx (255/256 columns skipped)
    let v0 = chunk::heightmap_version(sf);
    chunk::mark_skylight_hm_clean(sf);
    assert(!chunk::is_skylight_hm_dirty(sf));

    // No-op set_block_idx must NOT dirty heightmap or bump version
    chunk::set_block_idx(sf, chunk::block_index(3, -61, 4), blocks::GRASS_BLOCK);
    assert(!chunk::is_heightmap_dirty(sf));
    assert(!chunk::is_skylight_hm_dirty(sf));
    assert(chunk::heightmap_version(sf) == v0);

    // Mutating 1 column marks only that column dirty
    chunk::set_block_idx(sf, chunk::block_index(3, 120, 4), blocks::STONE);
    assert(chunk::is_heightmap_dirty(sf));
    assert(chunk::is_skylight_hm_dirty(sf));
    assert(chunk::heightmap_version(sf) == v0 + 1);
    assert(chunk::is_heightmap_col_dirty(sf, 3, 4));
    assert(!chunk::is_heightmap_col_dirty(sf, 0, 0));

    let inc_cols, inc_reads = chunk::recompute_heightmap_counted(sf);
    assert(inc_cols == 1);
    assert(!chunk::is_heightmap_dirty(sf));
    assert(chunk::surface_y(sf, 3, 4) == 120);
    assert(chunk::motion_blocking_y(sf, 3, 4) == 120);
    assert_exact_heightmap_parity(sf);

    // 3. Uniform-section skipping with tall sparse pillar at Y=250
    var pillar = chunk::Chunk {};
    terrain::generate_superflat(pillar, 1, 1);
    chunk::set_block_idx(pillar, chunk::block_index(0, 250, 0), blocks::STONE);
    chunk::mark_all_heightmap_dirty(pillar);
    let pillar_cols, pillar_reads = chunk::recompute_heightmap_counted(pillar);
    assert(pillar_cols == 256);
    assert_exact_heightmap_parity(pillar);
    // Naive scan from Y=255 to Y=-61 on 255 flat columns + 6 on pillar col = 255*317 + 6 = 80,841 reads.
    // Uniform-section skipping reads only section 19 (16) + section 0 (13) on 255 cols + 6 on pillar col = 7,401 reads.
    assert(pillar_reads < 10000);

    // 4. Uniform non-air section (0 block reads for all 256 columns)
    var uni_c = chunk::Chunk {};
    chunk::clear_blocks(uni_c);
    uni_c.block_secs[0] = chunk::encode_uniform_block(blocks::STONE);
    let uni_cols, uni_reads = chunk::recompute_heightmap_counted(uni_c);
    assert(uni_cols == 256 && uni_reads == 0);
    assert(chunk::surface_y(uni_c, 0, 0) == -49);
    assert(chunk::motion_blocking_y(uni_c, 15, 15) == -49);
    assert_exact_heightmap_parity(uni_c);

    // 5. Incremental set_block: non-solid vs solid/fluid, pillar break across empty sections, dirty-column set_block
    var sb = chunk::Chunk {};
    terrain::generate_superflat(sb, 2, 2);
    // Place non-solid torch above surface: WORLD_SURFACE rises, MOTION_BLOCKING stays -61
    chunk::set_block(sb, 5, 200, 7, blocks::TORCH);
    assert(!chunk::is_heightmap_dirty(sb));
    assert(chunk::surface_y(sb, 5, 7) == 200);
    assert(chunk::motion_blocking_y(sb, 5, 7) == -61);
    assert_exact_heightmap_parity(sb);

    // Place water at Y=100: MOTION_BLOCKING rises to 100, WORLD_SURFACE stays 200
    chunk::set_block(sb, 5, 100, 7, blocks::WATER);
    assert(chunk::surface_y(sb, 5, 7) == 200);
    assert(chunk::motion_blocking_y(sb, 5, 7) == 100);
    assert_exact_heightmap_parity(sb);

    // Break torch at Y=200: downward scan skips uniform air sections 15..11 and lands on water at Y=100
    chunk::set_block(sb, 5, 200, 7, blocks::AIR);
    assert(chunk::surface_y(sb, 5, 7) == 100);
    assert(chunk::motion_blocking_y(sb, 5, 7) == 100);
    assert_exact_heightmap_parity(sb);

    // Break water at Y=100: both drop back to -61
    chunk::set_block(sb, 5, 100, 7, blocks::AIR);
    assert(chunk::surface_y(sb, 5, 7) == -61);
    assert(chunk::motion_blocking_y(sb, 5, 7) == -61);
    assert_exact_heightmap_parity(sb);

    // Subsequent recompute_heightmap after set_block must do 0 work
    let post_sb_cols, post_sb_reads = chunk::recompute_heightmap_counted(sb);
    assert(post_sb_cols == 0 && post_sb_reads == 0);

    // set_block on a column that was previously dirtied by set_block_idx resolves it immediately
    chunk::set_block_idx(sb, chunk::block_index(8, 80, 8), blocks::STONE);
    assert(chunk::is_heightmap_col_dirty(sb, 8, 8));
    chunk::set_block(sb, 8, 90, 8, blocks::TORCH);
    assert(!chunk::is_heightmap_col_dirty(sb, 8, 8));
    assert(chunk::surface_y(sb, 8, 8) == 90);
    assert(chunk::motion_blocking_y(sb, 8, 8) == 80);
    assert_exact_heightmap_parity(sb);

    // 6. Overworld, Nether, and End full parity check + repeated clean recompute proxy
    var ow = chunk::Chunk {};
    terrain::generate_overworld(ow, 123456789, 0, 0);
    assert(!chunk::is_heightmap_dirty(ow));
    assert_exact_heightmap_parity(ow);
    let ow_clean_cols, ow_clean_reads = chunk::recompute_heightmap_counted(ow);
    assert(ow_clean_cols == 0 && ow_clean_reads == 0);
    chunk::mark_all_heightmap_dirty(ow);
    let ow_full_cols, ow_full_reads = chunk::recompute_heightmap_counted(ow);
    assert(ow_full_cols == 256);
    assert_exact_heightmap_parity(ow);

    var ne = chunk::Chunk {};
    dimension::generate_nether(ne, 42, 0, 0);
    assert_exact_heightmap_parity(ne);

    var en = chunk::Chunk {};
    dimension::generate_end(en, 42, 0, 0);
    assert_exact_heightmap_parity(en);

    print("PROXY_METRICS clean_cols=", clean_cols, " clean_reads=", clean_reads);
    print("PROXY_METRICS inc1_cols=", inc_cols, " inc1_reads=", inc_reads);
    print("PROXY_METRICS pillar_cols=", pillar_cols, " pillar_reads=", pillar_reads, " naive_reads=80841");
    print("PROXY_METRICS uniform_cols=", uni_cols, " uniform_reads=", uni_reads, " naive_reads=256");
    print("PROXY_METRICS ow_full_cols=", ow_full_cols, " ow_full_reads=", ow_full_reads);
    print("=== W13-BL01 ALL TESTS PASSED ===");
}
