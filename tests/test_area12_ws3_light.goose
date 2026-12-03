// WS3: Light Engine Parity Tests (Cross-chunk Sky/Block BFS, Darkness Removal, Border Integrity)
import std;
import lw from "../src";
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.light;

fn make_grid_two_x() -> chunk::Chunk[>..], i64[9] {
    var chunks: chunk::Chunk[>..] = [];
    var c0 = chunk::Chunk { cx: 0, cz: 0 };
    var c1 = chunk::Chunk { cx: 1, cz: 0 };
    chunk::clear_blocks(c0);
    chunk::clear_blocks(c1);
    chunk::fill_biomes(c0, chunk::BIOME_PLAINS);
    chunk::fill_biomes(c1, chunk::BIOME_PLAINS);
    chunk::recompute_heightmap(c0);
    chunk::recompute_heightmap(c1);
    chunks.push(c0);
    chunks.push(c1);
    var grid: i64[9] = [-1; 9];
    grid[4] = 0; // center (0, 0)
    grid[7] = 1; // east neighbor (1, 0)
    return chunks, grid;
}

fn test_cross_chunk_block_light_and_darkness() {
    var chunks, grid = make_grid_two_x();
    // Place torch (emission 14) at (15, 65, 8) in chunk (0, 0) right on the East border
    let cidx = chunk::block_index(15, 65, 8);
    let old_st = chunk::get_block_idx(chunks[0], cidx);
    chunk::set_block_idx(chunks[0], cidx, blocks::TORCH);
    var touched: u16 = 0;
    let changed = light::relight_block_change_3x3(chunks, grid, 15, 65, 8, old_st, blocks::TORCH, true, touched);
    assert(changed);
    assert((touched & ((1 as u16) << 4)) != 0);
    assert((touched & ((1 as u16) << 7)) != 0);
    assert(chunk::get_block_light_idx(chunks[0], cidx) == 14);
    assert(chunk::get_block_light_idx(chunks[1], chunk::block_index(0, 65, 8)) == 13);
    assert(chunk::get_block_light_idx(chunks[1], chunk::block_index(1, 65, 8)) == 12);
    assert(light::verify_border_integrity(chunks, grid));

    // Break torch -> darkness BFS must clear ghost light across chunk border
    chunk::set_block_idx(chunks[0], cidx, blocks::AIR);
    touched = 0;
    let changed2 = light::relight_block_change_3x3(chunks, grid, 15, 65, 8, blocks::TORCH, blocks::AIR, true, touched);
    assert(changed2);
    assert(chunk::get_block_light_idx(chunks[0], cidx) == 0);
    assert(chunk::get_block_light_idx(chunks[1], chunk::block_index(0, 65, 8)) == 0);
    assert(chunk::get_block_light_idx(chunks[1], chunk::block_index(1, 65, 8)) == 0);
    assert(light::verify_border_integrity(chunks, grid));
}

fn test_skylight_roof_and_semi_transparent_restore() {
    var chunks, grid = make_grid_two_x();
    let _ = light::recompute_3x3(chunks, grid, true);
    assert(chunk::get_sky_light_idx(chunks[0], chunk::block_index(8, 65, 8)) == 15);

    // Place opaque stone roof at y=70 and water (opacity 1) at y=68
    let roof_idx = chunk::block_index(8, 70, 8);
    let water_idx = chunk::block_index(8, 68, 8);
    chunk::set_block_idx(chunks[0], water_idx, blocks::WATER);
    chunk::set_block_idx(chunks[0], roof_idx, blocks::STONE);
    var touched: u16 = 0;
    let _ = light::relight_block_change_3x3(chunks, grid, 8, 70, 8, blocks::AIR, blocks::STONE, true, touched);
    assert(chunk::get_sky_light_idx(chunks[0], roof_idx) == 0);

    // Break roof -> skylight restores 15 at y=70, 15 at y=69, and 14 inside water at y=68
    chunk::set_block_idx(chunks[0], roof_idx, blocks::AIR);
    let _ = light::relight_block_change_3x3(chunks, grid, 8, 70, 8, blocks::STONE, blocks::AIR, true, touched);
    assert(chunk::get_sky_light_idx(chunks[0], roof_idx) == 15);
    assert(chunk::get_sky_light_idx(chunks[0], chunk::block_index(8, 69, 8)) == 15);
    assert(chunk::get_sky_light_idx(chunks[0], water_idx) == 14);
}

fn test_single_chunk_recompute_zero_alloc_reuse() {
    var c = chunk::Chunk { cx: 0, cz: 0 };
    chunk::clear_blocks(c);
    chunk::set_block(c, 8, 65, 8, blocks::GLOWSTONE);
    chunk::recompute_heightmap(c);
    light::recompute_all(c);
    assert(chunk::get_block_light_idx(c, chunk::block_index(8, 65, 8)) == 15);
    assert(chunk::get_block_light_idx(c, chunk::block_index(9, 65, 8)) == 14);
    assert(chunk::get_sky_light_idx(c, chunk::block_index(8, 66, 8)) == 15);
    assert(!c.light_dirty);
}

fn main() {
    test_cross_chunk_block_light_and_darkness();
    test_skylight_roof_and_semi_transparent_restore();
    test_single_chunk_recompute_zero_alloc_reuse();
    print("[PASS] test_area12_ws3_light (3 suites)\n");
}
