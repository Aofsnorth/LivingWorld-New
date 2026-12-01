// Deterministic parity tests for Vanilla 26.3 fluid flow, lava/water/basalt mixing,
// slope-finding BFS, waterlogging rules, and bubble columns
// (FlowingFluid.spread + LiquidBlock.shouldSpreadLiquid + LavaFluid.spreadTo + BubbleColumnBlock).
import std;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.world;
import lw.world.fluid;

fn advance_fluid_ticks(w: world::World&, n: i32) {
    for _ in n {
        world::tick(w);
        let _ = fluid::tick_scheduled(w);
    }
}

fn init_test_world(w: world::World&, seed: i64) {
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, seed);
    for cz in 4 {
        for cx in 4 {
            let _ = world::ensure_chunk(w, cx as i32, cz as i32);
        }
    }
}

fn build_stone_floor(w: world::World&, dim: i32, x0: i32, x1: i32, y: i32, z0: i32, z1: i32) {
    var x = x0;
    while x <= x1 {
        var z = z0;
        while z <= z1 {
            world::set_block_dim(w, dim, x, y, z, blocks::STONE);
            world::set_block_dim(w, dim, x, y + 1, z, blocks::AIR);
            z++;
        }
        x++;
    }
}

fn test_midair_water_and_lava_obsidian() {
    // Exact reproduction of core_scenarios.json#lava_and_water_cobblestone:
    // setblock 8 64 4 minecraft:water, setblock 10 64 4 minecraft:lava
    var w = world::World {};
    init_test_world(w, 12345);

    world::set_block(w, 8, 64, 4, blocks::WATER);
    world::set_block(w, 10, 64, 4, blocks::LAVA);

    // Tick 5: water source drops straight down to (8, 63, 4); no horizontal spread yet.
    advance_fluid_ticks(w, 5);
    assert(world::get_block(w, 8, 64, 4) == blocks::WATER);
    assert(world::get_block(w, 8, 63, 4) == blocks::WATER + 8);
    assert(world::get_block(w, 9, 64, 4) == blocks::AIR);
    assert(world::get_block(w, 10, 64, 4) == blocks::LAVA);

    // Tick 10: (8, 63, 4) is already water[level=8] (canBeReplacedWith=false),
    // so source (8, 64, 4) spreads horizontally to (9, 64, 4) = water[level=1],
    // which immediately triggers LiquidBlock.shouldSpreadLiquid on (10, 64, 4) -> OBSIDIAN!
    advance_fluid_ticks(w, 5);
    assert(world::get_block(w, 9, 64, 4) == blocks::WATER + 1);
    assert(world::get_block(w, 7, 64, 4) == blocks::WATER + 1);
    assert(world::get_block(w, 8, 64, 3) == blocks::WATER + 1);
    assert(world::get_block(w, 8, 64, 5) == blocks::WATER + 1);
    assert(world::get_block(w, 10, 64, 4) == blocks::OBSIDIAN);

    // Tick 20: side water[level=1] falls straight down without fanning further mid-air.
    advance_fluid_ticks(w, 10);
    assert(world::get_block(w, 9, 63, 4) == blocks::WATER + 8);
    assert(world::get_block(w, 9, 62, 4) == blocks::WATER + 8);
    assert(world::get_block(w, 10, 63, 4) == blocks::AIR);
    assert(world::get_block(w, 9, 63, 3) == blocks::AIR);
    assert(world::get_block(w, 6, 64, 4) == blocks::AIR);

    // Removing the mid-air source drains the cross and columns completely
    // (under vanilla WEST/EAST/DOWN/UP/NORTH/SOUTH neighbor update order, center column takes <=50t).
    world::set_block(w, 8, 64, 4, blocks::AIR);
    advance_fluid_ticks(w, 50);
    assert(world::get_block(w, 9, 64, 4) == blocks::AIR);
    assert(world::get_block(w, 7, 64, 4) == blocks::AIR);
    assert(world::get_block(w, 8, 63, 4) == blocks::AIR);
    assert(world::get_block(w, 9, 63, 4) == blocks::AIR);
}

fn test_immediate_lava_reactions() {
    var w = world::World {};
    init_test_world(w, 2026);

    // 1. Water placed directly ABOVE lava source -> immediate OBSIDIAN (0 ticks)
    world::set_block(w, 12, 64, 4, blocks::LAVA);
    world::set_block(w, 12, 65, 4, blocks::WATER);
    assert(world::get_block(w, 12, 64, 4) == blocks::OBSIDIAN);

    // 2. Water placed directly ABOVE flowing lava -> immediate COBBLESTONE (0 ticks)
    world::set_block(w, 16, 64, 4, blocks::LAVA + 2);
    world::set_block(w, 16, 65, 4, blocks::WATER);
    assert(world::get_block(w, 16, 64, 4) == blocks::COBBLESTONE);

    // 3. Lava source placed horizontally adjacent to water -> immediate OBSIDIAN (0 ticks)
    world::set_block(w, 20, 64, 4, blocks::WATER);
    world::set_block(w, 21, 64, 4, blocks::LAVA);
    assert(world::get_block(w, 21, 64, 4) == blocks::OBSIDIAN);

    // 4. Flowing lava placed horizontally adjacent to water -> immediate COBBLESTONE (0 ticks)
    world::set_block(w, 24, 64, 4, blocks::WATER);
    world::set_block(w, 25, 64, 4, blocks::LAVA + 2);
    assert(world::get_block(w, 25, 64, 4) == blocks::COBBLESTONE);

    // 5. Water placed BELOW lava does NOT turn lava into obsidian; lava falls onto water -> STONE
    world::set_block(w, 28, 63, 4, blocks::STONE);
    world::set_block(w, 28, 64, 4, blocks::WATER);
    world::set_block(w, 28, 65, 4, blocks::LAVA);
    assert(world::get_block(w, 28, 65, 4) == blocks::LAVA);
    assert(world::get_block(w, 28, 64, 4) == blocks::WATER);
    advance_fluid_ticks(w, 30);
    assert(world::get_block(w, 28, 64, 4) == blocks::STONE);

    // 6. Basalt generator: lava over soul_soil adjacent to blue_ice -> immediate BASALT (0 ticks)
    let soul_soil = blocks::id_by_name("minecraft:soul_soil");
    let blue_ice = blocks::id_by_name("minecraft:blue_ice");
    let basalt = blocks::id_by_name("minecraft:basalt");
    assert(soul_soil != blocks::AIR && blue_ice != blocks::AIR && basalt != blocks::AIR);
    world::set_block(w, 32, 63, 4, soul_soil);
    world::set_block(w, 33, 64, 4, blue_ice);
    world::set_block(w, 32, 64, 4, blocks::LAVA);
    assert(world::get_block(w, 32, 64, 4) == basalt);
}

fn test_cobblestone_generator() {
    // Classic 4-block horizontal cobblestone generator:
    // [water (4,20,10)] [water+1 (5,20,10) over hole] [air -> cobble (6,20,10)] [lava (7,20,10)]
    var w = world::World {};
    init_test_world(w, 3030);

    // Build stone trough at y=19..20
    for x in 3..9 {
        for z in 9..12 {
            world::set_block(w, x as i32, 19, z as i32, blocks::STONE);
            if z == 9 || z == 11 || x == 3 || x == 8 {
                world::set_block(w, x as i32, 20, z as i32, blocks::STONE);
            }
        }
    }
    // 1-block drop-off hole under (5, 20, 10)
    world::set_block(w, 5, 19, 10, blocks::AIR);
    world::set_block(w, 5, 18, 10, blocks::STONE);

    world::set_block(w, 4, 20, 10, blocks::WATER);
    world::set_block(w, 7, 20, 10, blocks::LAVA);

    // After 15 ticks water reaches (5, 20, 10) and drops into (5, 19, 10), stopping before (6, 20, 10).
    advance_fluid_ticks(w, 15);
    assert(world::get_block(w, 5, 20, 10) == blocks::WATER + 1);
    assert(world::get_block(w, 5, 19, 10) == blocks::WATER + 8);
    assert(world::get_block(w, 6, 20, 10) == blocks::AIR);

    // After 35 total ticks lava flows into (6, 20, 10) and immediately solidifies into COBBLESTONE!
    advance_fluid_ticks(w, 20);
    assert(world::get_block(w, 6, 20, 10) == blocks::COBBLESTONE);
    assert(world::get_block(w, 5, 20, 10) == blocks::WATER + 1);
    assert(world::get_block(w, 7, 20, 10) == blocks::LAVA);

    // Mining the cobblestone regenerates a new cobblestone block after 35 ticks.
    world::set_block(w, 6, 20, 10, blocks::AIR);
    advance_fluid_ticks(w, 35);
    assert(world::get_block(w, 6, 20, 10) == blocks::COBBLESTONE);
}

fn test_water_flow_delay_and_infinite_source() {
    var w = world::World {};
    init_test_world(w, 4040);

    // 1. Exact 5-tick delay per step & flow distance 7
    build_stone_floor(w, world::DIM_OVERWORLD, 2, 20, 29, 2, 18);
    world::set_block(w, 10, 30, 10, blocks::WATER);
    advance_fluid_ticks(w, 4);
    assert(world::get_block(w, 11, 30, 10) == blocks::AIR);
    advance_fluid_ticks(w, 1);
    assert(world::get_block(w, 11, 30, 10) == blocks::WATER + 1);
    advance_fluid_ticks(w, 35);
    for d in 7 {
        let dist = (d as i32) + 1;
        assert(world::get_block(w, 10 + dist, 30, 10) == blocks::WATER + (dist as u16));
    }
    assert(world::get_block(w, 18, 30, 10) == blocks::AIR);

    // 2. Infinite water source over water source (not just solid ground)
    build_stone_floor(w, world::DIM_OVERWORLD, 24, 30, 28, 8, 12);
    world::set_block(w, 26, 29, 10, blocks::WATER);
    world::set_block(w, 27, 29, 10, blocks::WATER);
    world::set_block(w, 28, 29, 10, blocks::WATER);
    world::set_block(w, 26, 30, 10, blocks::WATER);
    world::set_block(w, 28, 30, 10, blocks::WATER);
    advance_fluid_ticks(w, 15);
    assert(world::get_block(w, 27, 30, 10) == blocks::WATER);

    // 3. Infinite water source takes priority over falling water from above (Vanilla getNewLiquid)
    build_stone_floor(w, world::DIM_OVERWORLD, 32, 38, 29, 8, 12);
    world::set_block(w, 34, 30, 10, blocks::WATER);
    world::set_block(w, 36, 30, 10, blocks::WATER);
    world::set_block(w, 35, 31, 10, blocks::WATER);
    world::set_block(w, 35, 30, 10, blocks::WATER + 8);
    advance_fluid_ticks(w, 10);
    assert(world::get_block(w, 35, 30, 10) == blocks::WATER);

    // 4. Lava does NOT form infinite source
    build_stone_floor(w, world::DIM_OVERWORLD, 40, 50, 29, 6, 14);
    world::set_block(w, 44, 30, 10, blocks::LAVA);
    world::set_block(w, 46, 30, 10, blocks::LAVA);
    advance_fluid_ticks(w, 70);
    assert(world::get_block(w, 45, 30, 10) == blocks::LAVA + 2);
}

fn test_slope_finding_bfs() {
    var w = world::World {};
    init_test_world(w, 5050);

    // 1. Water seeks a drop-off at exact distance 4 (within 4-block BFS range)
    build_stone_floor(w, world::DIM_OVERWORLD, 2, 18, 39, 2, 18);
    world::set_block(w, 14, 39, 10, blocks::AIR);
    world::set_block(w, 10, 40, 10, blocks::WATER);
    advance_fluid_ticks(w, 25);
    assert(world::get_block(w, 11, 40, 10) == blocks::WATER + 1);
    assert(world::get_block(w, 14, 39, 10) == blocks::WATER + 8);
    assert(world::get_block(w, 9, 40, 10) == blocks::AIR);
    assert(world::get_block(w, 10, 40, 9) == blocks::AIR);
    assert(world::get_block(w, 10, 40, 11) == blocks::AIR);

    // 2. Drop-off at distance 6 is outside Vanilla 26.3 getSlopeFindDistance()=4 (5 blocks from origin) -> spreads in all 4 directions
    build_stone_floor(w, world::DIM_OVERWORLD, 22, 38, 39, 2, 18);
    world::set_block(w, 36, 39, 10, blocks::AIR);
    world::set_block(w, 30, 40, 10, blocks::WATER);
    advance_fluid_ticks(w, 10);
    assert(world::get_block(w, 31, 40, 10) == blocks::WATER + 1);
    assert(world::get_block(w, 29, 40, 10) == blocks::WATER + 1);
    assert(world::get_block(w, 30, 40, 9) == blocks::WATER + 1);
    assert(world::get_block(w, 30, 40, 11) == blocks::WATER + 1);

    // 3. Water seeks drop-off into an existing water source pool 1 block below
    build_stone_floor(w, world::DIM_OVERWORLD, 2, 18, 39, 24, 38);
    world::set_block(w, 13, 38, 30, blocks::STONE);
    world::set_block(w, 13, 39, 30, blocks::WATER);
    world::set_block(w, 10, 40, 30, blocks::WATER);
    advance_fluid_ticks(w, 15);
    assert(world::get_block(w, 11, 40, 30) == blocks::WATER + 1);
    assert(world::get_block(w, 9, 40, 30) == blocks::AIR);

    // 4. Overworld lava seeks drop-off within 2 blocks, ignores drop-off at distance 3
    build_stone_floor(w, world::DIM_OVERWORLD, 22, 38, 39, 24, 38);
    world::set_block(w, 32, 39, 30, blocks::AIR);
    world::set_block(w, 30, 40, 30, blocks::LAVA);
    advance_fluid_ticks(w, 35);
    assert(world::get_block(w, 31, 40, 30) == blocks::LAVA + 2);
    assert(world::get_block(w, 29, 40, 30) == blocks::AIR);
}

fn test_lava_dimensions_timing_and_distance() {
    var w = world::World {};
    init_test_world(w, 6060);

    // Timing constants check
    assert(fluid::tick_delay_for(world::DIM_OVERWORLD, blocks::WATER) == 5);
    assert(fluid::tick_delay_for(world::DIM_OVERWORLD, blocks::BUBBLE_COLUMN_UP) == 5);
    assert(fluid::tick_delay_for(world::DIM_OVERWORLD, blocks::LAVA) == 30);
    assert(fluid::tick_delay_for(world::DIM_NETHER, blocks::LAVA) == 10);
    assert(fluid::tick_delay_for(world::DIM_END, blocks::LAVA) == 30);

    // Overworld lava: 30-tick delay, distance 3 (levels 2, 4, 6)
    build_stone_floor(w, world::DIM_OVERWORLD, 4, 16, 49, 4, 16);
    world::set_block(w, 10, 50, 10, blocks::LAVA);
    advance_fluid_ticks(w, 29);
    assert(world::get_block(w, 11, 50, 10) == blocks::AIR);
    advance_fluid_ticks(w, 1);
    assert(world::get_block(w, 11, 50, 10) == blocks::LAVA + 2);
    advance_fluid_ticks(w, 90);
    assert(world::get_block(w, 12, 50, 10) == blocks::LAVA + 4);
    assert(world::get_block(w, 13, 50, 10) == blocks::LAVA + 6);
    assert(world::get_block(w, 14, 50, 10) == blocks::AIR);

    // Nether lava: 10-tick delay, distance 7 (levels 1..7)
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 0, 0);
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 1, 0);
    build_stone_floor(w, world::DIM_NETHER, 4, 20, 49, 4, 16);
    world::set_block_dim(w, world::DIM_NETHER, 10, 50, 10, blocks::LAVA);
    advance_fluid_ticks(w, 9);
    assert(world::get_block_dim(w, world::DIM_NETHER, 11, 50, 10) == blocks::AIR);
    advance_fluid_ticks(w, 1);
    assert(world::get_block_dim(w, world::DIM_NETHER, 11, 50, 10) == blocks::LAVA + 1);
    advance_fluid_ticks(w, 70);
    assert(world::get_block_dim(w, world::DIM_NETHER, 17, 50, 10) == blocks::LAVA + 7);
    assert(world::get_block_dim(w, world::DIM_NETHER, 18, 50, 10) == blocks::AIR);
}

fn test_waterlogging_rules() {
    var w = world::World {};
    init_test_world(w, 7070);

    let slab_dry_i = blocks::id_by_state_str("minecraft:oak_slab[type=bottom,waterlogged=false]");
    let slab_wet_i = blocks::id_by_state_str("minecraft:oak_slab[type=bottom,waterlogged=true]");
    let slab_dbl_i = blocks::id_by_state_str("minecraft:oak_slab[type=double,waterlogged=false]");
    assert(slab_dry_i >= 0 && slab_wet_i >= 0 && slab_dbl_i >= 0);
    let slab_dry = slab_dry_i as u16;
    let slab_wet = slab_wet_i as u16;
    let slab_dbl = slab_dbl_i as u16;

    // 1. Waterloggability & placement rules
    assert(fluid::is_waterloggable(slab_dry));
    assert(fluid::is_waterloggable(slab_wet));
    assert(!fluid::is_waterloggable(slab_dbl));
    assert(!fluid::is_waterloggable(blocks::STONE));
    assert(!fluid::is_waterloggable(blocks::WATER));

    assert(fluid::waterlog_on_place(slab_dry, blocks::WATER) == slab_wet);
    assert(fluid::waterlog_on_place(slab_dry, blocks::BUBBLE_COLUMN_UP) == slab_wet);
    assert(fluid::waterlog_on_place(slab_dry, blocks::WATER + 2) == slab_dry);
    assert(fluid::waterlog_on_place(slab_dry, blocks::AIR) == slab_dry);

    // 2. Waterlogging in-place triggers water outflow; slab never drains
    build_stone_floor(w, world::DIM_OVERWORLD, 2, 18, 19, 2, 18);
    world::set_block(w, 10, 20, 10, slab_dry);
    assert(fluid::try_waterlog_block(w, world::DIM_OVERWORLD, 10, 20, 10));
    assert(world::get_block(w, 10, 20, 10) == slab_wet);
    assert(fluid::tick_delay_for(world::DIM_OVERWORLD, slab_wet) == 5);
    advance_fluid_ticks(w, 15);
    assert(world::get_block(w, 10, 20, 10) == slab_wet);
    assert(world::get_block(w, 11, 20, 10) == blocks::WATER + 1);
    assert(world::get_block(w, 12, 20, 10) == blocks::WATER + 2);

    // 3. Draining waterlogged slab reverts to dry slab and drains outflow to AIR
    assert(fluid::try_drain_waterlogged(w, world::DIM_OVERWORLD, 10, 20, 10));
    assert(world::get_block(w, 10, 20, 10) == slab_dry);
    advance_fluid_ticks(w, 40);
    assert(world::get_block(w, 11, 20, 10) == blocks::AIR);
    assert(world::get_block(w, 12, 20, 10) == blocks::AIR);

    // 4. Falling lava onto waterlogged slab does NOT overwrite slab with STONE
    world::set_block(w, 20, 20, 10, slab_wet);
    world::set_block(w, 20, 21, 10, blocks::LAVA);
    advance_fluid_ticks(w, 35);
    assert(world::get_block(w, 20, 20, 10) == slab_wet);
}

fn test_bubble_columns() {
    var w = world::World {};
    init_test_world(w, 8080);

    // 1. Soul sand -> upward bubble column across water source stack; replacing base reverts to WATER
    world::set_block(w, 10, 20, 10, blocks::SOUL_SAND);
    world::set_block(w, 10, 21, 10, blocks::WATER);
    world::set_block(w, 10, 22, 10, blocks::WATER);
    world::set_block(w, 10, 23, 10, blocks::WATER);
    assert(world::get_block(w, 10, 21, 10) == blocks::BUBBLE_COLUMN_UP);
    assert(world::get_block(w, 10, 22, 10) == blocks::BUBBLE_COLUMN_UP);
    assert(world::get_block(w, 10, 23, 10) == blocks::BUBBLE_COLUMN_UP);
    world::set_block(w, 10, 20, 10, blocks::STONE);
    assert(world::get_block(w, 10, 21, 10) == blocks::WATER);
    assert(world::get_block(w, 10, 22, 10) == blocks::WATER);
    assert(world::get_block(w, 10, 23, 10) == blocks::WATER);

    // 2. Magma block -> downward drag bubble column across water source stack
    world::set_block(w, 14, 20, 10, blocks::MAGMA_BLOCK);
    world::set_block(w, 14, 21, 10, blocks::WATER);
    world::set_block(w, 14, 22, 10, blocks::WATER);
    assert(world::get_block(w, 14, 21, 10) == blocks::BUBBLE_COLUMN_DRAG);
    assert(world::get_block(w, 14, 22, 10) == blocks::BUBBLE_COLUMN_DRAG);

    // 3. Flowing water over soul sand does NOT turn into a bubble column
    world::set_block(w, 18, 20, 10, blocks::SOUL_SAND);
    world::set_block(w, 18, 21, 10, blocks::WATER + 2);
    assert(world::get_block(w, 18, 21, 10) == blocks::WATER + 2);

    // 4. Infinite water source forming directly over soul sand becomes BUBBLE_COLUMN_UP
    build_stone_floor(w, world::DIM_OVERWORLD, 17, 29, 20, 4, 16);
    world::set_block(w, 23, 20, 10, blocks::SOUL_SAND);
    world::set_block(w, 22, 21, 10, blocks::WATER);
    world::set_block(w, 24, 21, 10, blocks::WATER);
    advance_fluid_ticks(w, 15);
    assert(world::get_block(w, 23, 21, 10) == blocks::BUBBLE_COLUMN_UP);

    // 5. Bubble column vertical velocity physics helpers (upward vs drag, submerged vs surface)
    let up_sub = fluid::bubble_column_push_vy(blocks::BUBBLE_COLUMN_UP, 0.0, false);
    assert(up_sub > 0.05 && up_sub < 0.07);
    let up_cap = fluid::bubble_column_push_vy(blocks::BUBBLE_COLUMN_UP, 0.69, false);
    assert(up_cap > 0.699 && up_cap < 0.701);
    let up_surf = fluid::bubble_column_push_vy(blocks::BUBBLE_COLUMN_UP, 1.75, true);
    assert(up_surf > 1.799 && up_surf < 1.801);
    let drag_sub = fluid::bubble_column_push_vy(blocks::BUBBLE_COLUMN_DRAG, 0.0, false);
    assert(drag_sub < -0.02 && drag_sub > -0.04);
    let drag_cap = fluid::bubble_column_push_vy(blocks::BUBBLE_COLUMN_DRAG, -0.29, false);
    assert(drag_cap < -0.299 && drag_cap > -0.301);
    let drag_surf = fluid::bubble_column_push_vy(blocks::BUBBLE_COLUMN_DRAG, -0.89, true);
    assert(drag_surf < -0.899 && drag_surf > -0.901);

    // 6. Lava ticking adjacent to bubble column converts to OBSIDIAN (source) / COBBLESTONE (flowing)
    world::set_block(w, 30, 20, 10, blocks::SOUL_SAND);
    world::set_block(w, 30, 21, 10, blocks::WATER);
    assert(world::get_block(w, 30, 21, 10) == blocks::BUBBLE_COLUMN_UP);
    world::set_block(w, 31, 20, 10, blocks::STONE);
    world::set_block(w, 31, 21, 10, blocks::LAVA);
    advance_fluid_ticks(w, 35);
    assert(world::get_block(w, 31, 21, 10) == blocks::OBSIDIAN);
}

fn run_all() {
    test_midair_water_and_lava_obsidian();
    test_immediate_lava_reactions();
    test_cobblestone_generator();
    test_water_flow_delay_and_infinite_source();
    test_slope_finding_bfs();
    test_lava_dimensions_timing_and_distance();
    test_waterlogging_rules();
    test_bubble_columns();
}

fn main() {
    run_all();
    print("[PASS] test_fluid_parity\n");
}
