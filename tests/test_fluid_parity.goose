// Deterministic parity tests for Vanilla 26.3 fluid flow & lava/water mixing
// (FlowingFluid.spread + LiquidBlock.shouldSpreadLiquid + LavaFluid.spreadTo).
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
    for cz in 3 {
        for cx in 3 {
            let _ = world::ensure_chunk(w, cx as i32, cz as i32);
        }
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

    // Removing the mid-air source drains the cross and columns completely.
    world::set_block(w, 8, 64, 4, blocks::AIR);
    advance_fluid_ticks(w, 40);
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

    // After 10 ticks water reaches (5, 20, 10) and drops into (5, 19, 10), stopping before (6, 20, 10).
    advance_fluid_ticks(w, 15);
    assert(world::get_block(w, 5, 20, 10) == blocks::WATER + 1);
    assert(world::get_block(w, 5, 19, 10) == blocks::WATER + 8);
    assert(world::get_block(w, 6, 20, 10) == blocks::AIR);

    // After 30 total ticks lava flows into (6, 20, 10) and immediately solidifies into COBBLESTONE!
    advance_fluid_ticks(w, 20);
    assert(world::get_block(w, 6, 20, 10) == blocks::COBBLESTONE);
    assert(world::get_block(w, 5, 20, 10) == blocks::WATER + 1);
    assert(world::get_block(w, 7, 20, 10) == blocks::LAVA);

    // Mining the cobblestone regenerates a new cobblestone block after 30 ticks.
    world::set_block(w, 6, 20, 10, blocks::AIR);
    advance_fluid_ticks(w, 35);
    assert(world::get_block(w, 6, 20, 10) == blocks::COBBLESTONE);
}

fn main() {
    test_midair_water_and_lava_obsidian();
    test_immediate_lava_reactions();
    test_cobblestone_generator();
    print("[PASS] test_fluid_parity\n");
}
