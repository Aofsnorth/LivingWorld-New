// Deterministic parity tests for BP7:
// - Java 26.3 Scheduled-Tick Priority Queue (TickPriority, FIFO sub-tick order, dedup)
// - Vanilla Neighbor-Update Direction Order (WEST, EAST, DOWN, UP, NORTH, SOUTH)
// - Observer 2-Tick Pulse Trigger Helper
// - Block Support Rules (`can_survive`) for all 10 required block families
// - Fence connection updates when a neighboring stair or slab changes
// Zero hardcoded raw block IDs: all block states resolved via `blocks::*`.
import std;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.world;
import lw.world.world.support;

fn init_test_world(w: world::World&, seed: i64) {
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, seed);
    for cz in 3 {
        for cx in 3 {
            let _ = world::ensure_chunk(w, cx as i32, cz as i32);
        }
    }
}

fn must_state(s: const u8[:]) -> u16 {
    let id = blocks::id_by_state_str(s);
    assert(id >= 0);
    return id as u16;
}

fn must_block(name: const u8[:]) -> u16 {
    let id = blocks::id_by_name(name);
    assert(id != blocks::AIR);
    return id;
}

fn test_tick_priority_and_pq_fifo_dedup() {
    // 1. TickPriority enum values match Java 26.3 (-3..3)
    assert(world::tick_priority_value(world::TickPriority.ExtremelyHigh) == -3);
    assert(world::tick_priority_value(world::TickPriority.VeryHigh) == -2);
    assert(world::tick_priority_value(world::TickPriority.High) == -1);
    assert(world::tick_priority_value(world::TickPriority.Normal) == 0);
    assert(world::tick_priority_value(world::TickPriority.Low) == 1);
    assert(world::tick_priority_value(world::TickPriority.VeryLow) == 2);
    assert(world::tick_priority_value(world::TickPriority.ExtremelyLow) == 3);
    assert(world::tick_priority_clamp(-99) == world::TICK_PRIORITY_EXTREMELY_HIGH);
    assert(world::tick_priority_clamp(99) == world::TICK_PRIORITY_EXTREMELY_LOW);

    // 2. PriorityTickQueue: ordering by (due_tick, priority, sub_tick_order)
    var q = world::PriorityTickQueue {};
    let repeater_kind = blocks::default_state_id(must_block("minecraft:repeater"));
    let torch_kind = blocks::default_state_id(blocks::REDSTONE_TORCH);
    let observer_kind = blocks::default_state_id(must_block("minecraft:observer"));

    // Schedule all 7 priorities at the same due_tick (delay=2 from tick 10 -> due=12) in reverse order
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 7, 64, 0, 10, 2, repeater_kind, world::TickPriority.ExtremelyLow));
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 6, 64, 0, 10, 2, repeater_kind, world::TickPriority.VeryLow));
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 5, 64, 0, 10, 2, repeater_kind, world::TickPriority.Low));
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 4, 64, 0, 10, 2, repeater_kind, world::TickPriority.Normal));
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 3, 64, 0, 10, 2, repeater_kind, world::TickPriority.High));
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 2, 64, 0, 10, 2, repeater_kind, world::TickPriority.VeryHigh));
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 1, 64, 0, 10, 2, repeater_kind, world::TickPriority.ExtremelyHigh));

    // Deduplication by (dim, x, y, z, block_kind)
    assert(!world::pq_schedule(q, world::DIM_OVERWORLD, 4, 64, 0, 10, 1, repeater_kind, world::TickPriority.ExtremelyHigh));
    // Different block_kind at same pos IS allowed
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 4, 64, 0, 10, 2, torch_kind, world::TickPriority.Normal));
    // Different dimension at same pos & block_kind IS allowed
    assert(world::pq_schedule(q, world::DIM_NETHER, 4, 64, 0, 10, 2, repeater_kind, world::TickPriority.Normal));

    // Earlier due_tick runs before everything else regardless of priority
    assert(world::pq_schedule(q, world::DIM_OVERWORLD, 99, 64, 0, 10, 1, observer_kind, world::TickPriority.ExtremelyLow));

    var drained: world::OrderedScheduledTick[>..] = [];
    // At tick 11, only the delay=1 tick is due
    let n11 = world::pq_drain_due(q, 11, 64, drained);
    assert(n11 == 1);
    assert(drained[0].x == 99 && drained[0].due_tick == 11);

    // At tick 12, remaining 9 ticks drain in strict priority + FIFO sub_tick_order
    drained.clear();
    let n12 = world::pq_drain_due(q, 12, 64, drained);
    assert(n12 == 9);
    assert(drained[0].x == 1 && drained[0].priority == world::TICK_PRIORITY_EXTREMELY_HIGH);
    assert(drained[1].x == 2 && drained[1].priority == world::TICK_PRIORITY_VERY_HIGH);
    assert(drained[2].x == 3 && drained[2].priority == world::TICK_PRIORITY_HIGH);
    // Three Normal ticks at due=12 must come out in exact FIFO insertion order:
    // (Overworld repeater_kind) -> (Overworld torch_kind) -> (Nether repeater_kind)
    assert(drained[3].dim == world::DIM_OVERWORLD && drained[3].block_kind == repeater_kind);
    assert(drained[4].dim == world::DIM_OVERWORLD && drained[4].block_kind == torch_kind);
    assert(drained[5].dim == world::DIM_NETHER && drained[5].block_kind == repeater_kind);
    assert(drained[3].sub_tick_order < drained[4].sub_tick_order);
    assert(drained[4].sub_tick_order < drained[5].sub_tick_order);
    assert(drained[6].x == 5 && drained[6].priority == world::TICK_PRIORITY_LOW);
    assert(drained[7].x == 6 && drained[7].priority == world::TICK_PRIORITY_VERY_LOW);
    assert(drained[8].x == 7 && drained[8].priority == world::TICK_PRIORITY_EXTREMELY_LOW);
    assert(world::pq_len(q) == 0);

    // 3. Stress deterministic FIFO across 16 same-tick, same-priority insertions
    for i in 16 {
        assert(world::pq_schedule(
            q,
            world::DIM_OVERWORLD,
            i as i32,
            64,
            10,
            20,
            2,
            repeater_kind,
            world::TickPriority.Normal,
        ));
    }
    for i in 16 {
        let st, ok = world::pq_pop(q);
        assert(ok);
        assert(st.x == (i as i32));
    }
}

fn test_world_scheduler_fifo_and_priority() {
    var w = world::World {};
    init_test_world(w, 1001);

    // Schedule 10 ticks at same due_tick and Normal priority -> must pop in exact FIFO order
    for i in 10 {
        world::schedule_tick_priority(
            w,
            world::DIM_OVERWORLD,
            i as i32,
            64,
            5,
            3,
            world::TICK_KIND_REDSTONE,
            world::TickPriority.Normal,
        );
    }
    // Insert a High priority tick at the same due_tick -> must pop BEFORE all Normal ticks
    world::schedule_tick_priority(
        w,
        world::DIM_OVERWORLD,
        50,
        64,
        5,
        3,
        world::TICK_KIND_REDSTONE,
        world::TickPriority.High,
    );
    // Insert a Low priority tick at the same due_tick -> must pop AFTER all Normal ticks
    world::schedule_tick_priority(
        w,
        world::DIM_OVERWORLD,
        60,
        64,
        5,
        3,
        world::TICK_KIND_REDSTONE,
        world::TickPriority.Low,
    );

    // Deduplicate existing (5, 64, 5, REDSTONE) with same due/priority -> count stays 12
    assert(world::scheduled_tick_count(w) == 12);
    world::schedule_tick_priority(
        w,
        world::DIM_OVERWORLD,
        5,
        64,
        5,
        3,
        world::TICK_KIND_REDSTONE,
        world::TickPriority.Normal,
    );
    assert(world::scheduled_tick_count(w) == 12);

    let first, ok0 = world::pop_scheduled_tick(w);
    assert(ok0 && first.x == 50 && first.priority == world::TICK_PRIORITY_HIGH);

    for i in 10 {
        let st, ok = world::pop_scheduled_tick(w);
        assert(ok && st.x == (i as i32));
    }

    let last, okl = world::pop_scheduled_tick(w);
    assert(okl && last.x == 60 && last.priority == world::TICK_PRIORITY_LOW);
    assert(world::scheduled_tick_count(w) == 0);
}

fn test_neighbor_update_order() {
    let order = world::neighbor_update_order();
    // Exact Vanilla Java 26.3 NeighborUpdater.UPDATE_ORDER: WEST, EAST, DOWN, UP, NORTH, SOUTH
    assert(order[0].dir == world::NEIGHBOR_DIR_WEST && order[0].dx == -1 && order[0].dy == 0 && order[0].dz == 0);
    assert(order[1].dir == world::NEIGHBOR_DIR_EAST && order[1].dx == 1 && order[1].dy == 0 && order[1].dz == 0);
    assert(order[2].dir == world::NEIGHBOR_DIR_DOWN && order[2].dx == 0 && order[2].dy == -1 && order[2].dz == 0);
    assert(order[3].dir == world::NEIGHBOR_DIR_UP && order[3].dx == 0 && order[3].dy == 1 && order[3].dz == 0);
    assert(order[4].dir == world::NEIGHBOR_DIR_NORTH && order[4].dx == 0 && order[4].dy == 0 && order[4].dz == -1);
    assert(order[5].dir == world::NEIGHBOR_DIR_SOUTH && order[5].dx == 0 && order[5].dy == 0 && order[5].dz == 1);

    var w = world::World {};
    init_test_world(w, 1002);
    var neighbors: world::NeighborPos[>..] = [];
    let n = world::collect_neighbor_updates(w, world::DIM_OVERWORLD, 10, 64, 10, -1, neighbors);
    assert(n == 6);
    assert(neighbors[0].x == 9 && neighbors[0].y == 64 && neighbors[0].z == 10);
    assert(neighbors[1].x == 11 && neighbors[1].y == 64 && neighbors[1].z == 10);
    assert(neighbors[2].x == 10 && neighbors[2].y == 63 && neighbors[2].z == 10);
    assert(neighbors[3].x == 10 && neighbors[3].y == 65 && neighbors[3].z == 10);
    assert(neighbors[4].x == 10 && neighbors[4].y == 64 && neighbors[4].z == 9);
    assert(neighbors[5].x == 10 && neighbors[5].y == 64 && neighbors[5].z == 11);

    // Skip EAST (dir=1) -> 5 neighbors in remaining vanilla order
    neighbors.clear();
    let n5 = world::collect_neighbor_updates(w, world::DIM_OVERWORLD, 10, 64, 10, world::NEIGHBOR_DIR_EAST, neighbors);
    assert(n5 == 5);
    assert(neighbors[0].dir == world::NEIGHBOR_DIR_WEST);
    assert(neighbors[1].dir == world::NEIGHBOR_DIR_DOWN);
    assert(neighbors[2].dir == world::NEIGHBOR_DIR_UP);
    assert(neighbors[3].dir == world::NEIGHBOR_DIR_NORTH);
    assert(neighbors[4].dir == world::NEIGHBOR_DIR_SOUTH);
}

fn test_observer_two_tick_pulse() {
    var w = world::World {};
    init_test_world(w, 1003);

    let obs_west = must_state("minecraft:observer[facing=west,powered=false]");
    let obs_east = must_state("minecraft:observer[facing=east,powered=false]");

    // Place observer at (11, 64, 10) facing WEST (watching (10, 64, 10))
    world::set_block(w, 11, 64, 10, obs_west);
    // Place observer at (9, 64, 10) facing WEST (facing AWAY from (10, 64, 10))
    world::set_block(w, 9, 64, 10, obs_west);
    // Place observer at (10, 64, 11) facing EAST (NOT watching (10, 64, 10))
    world::set_block(w, 10, 64, 11, obs_east);

    // Trigger around (10, 64, 10) -> only (11, 64, 10) should be triggered!
    let trig1 = world::trigger_adjacent_observers(w, 10, 64, 10);
    assert(trig1 == 1);
    assert(world::has_scheduled_tick(w, world::DIM_OVERWORLD, 11, 64, 10, world::TICK_KIND_REDSTONE));

    // Calling again while already pending deduplicates -> returns 0
    let trig2 = world::trigger_adjacent_observers(w, 10, 64, 10);
    assert(trig2 == 0);

    // Advance 1 tick -> not due yet (delay is 2)
    world::tick(w);
    assert(w.due_redstone.len == 0);
    assert(!world::observer_is_powered(world::get_block(w, 11, 64, 10)));

    // Advance 2nd tick -> due! Step pulse -> powered=true and schedules 2-tick turn-off
    world::tick(w);
    assert(w.due_redstone.len == 1);
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_redstone(w, due);
    assert(due[0].x == 11 && due[0].y == 64 && due[0].z == 10);
    assert(world::step_observer_pulse_dim(w, world::DIM_OVERWORLD, 11, 64, 10));
    assert(world::observer_is_powered(world::get_block(w, 11, 64, 10)));

    // 1 tick later -> still powered
    world::tick(w);
    assert(w.due_redstone.len == 0);
    assert(world::observer_is_powered(world::get_block(w, 11, 64, 10)));

    // 2 ticks later -> turn-off tick due -> powered=false
    world::tick(w);
    assert(w.due_redstone.len == 1);
    due.clear();
    world::drain_due_redstone(w, due);
    assert(world::step_observer_pulse_dim(w, world::DIM_OVERWORLD, 11, 64, 10));
    assert(!world::observer_is_powered(world::get_block(w, 11, 64, 10)));
}

fn test_can_survive_torches_rails_carpets_signs_banners() {
    var w = world::World {};
    init_test_world(w, 1004);

    let oak_fence = must_block("minecraft:oak_fence");
    let wall_torch_east = must_state("minecraft:wall_torch[facing=east]");
    let rail_flat = must_state("minecraft:rail[shape=north_south]");
    let rail_asc_east = must_state("minecraft:rail[shape=ascending_east]");
    let slab_top = must_state("minecraft:stone_slab[type=top,waterlogged=false]");
    let slab_bot = must_state("minecraft:stone_slab[type=bottom,waterlogged=false]");
    let red_carpet = must_block("minecraft:red_carpet");
    let oak_sign = must_block("minecraft:oak_sign");
    let oak_wall_sign_east = must_state("minecraft:oak_wall_sign[facing=east,waterlogged=false]");
    let oak_hanging_sign = must_block("minecraft:oak_hanging_sign");
    let white_banner = must_block("minecraft:white_banner");
    let white_wall_banner_east = must_state("minecraft:white_wall_banner[facing=east]");

    // 1. Torches & Wall Torches
    world::set_block(w, 4, 64, 4, blocks::STONE);
    assert(world::can_survive(w, 4, 65, 4, blocks::TORCH));
    assert(world::can_survive(w, 5, 64, 4, wall_torch_east));
    world::set_block(w, 4, 64, 4, oak_fence);
    assert(world::can_survive(w, 4, 65, 4, blocks::TORCH));       // floor torch survives on fence
    assert(!world::can_survive(w, 5, 64, 4, wall_torch_east));    // wall torch fails on fence
    world::set_block(w, 4, 64, 4, blocks::AIR);
    assert(!world::can_survive(w, 4, 65, 4, blocks::TORCH));

    // 2. Rails (flat + ascending)
    world::set_block(w, 8, 64, 4, slab_top);
    assert(world::can_survive(w, 8, 65, 4, rail_flat));
    world::set_block(w, 8, 64, 4, slab_bot);
    assert(!world::can_survive(w, 8, 65, 4, rail_flat));
    world::set_block(w, 8, 64, 4, blocks::STONE);
    world::set_block(w, 9, 65, 4, blocks::AIR);
    assert(!world::can_survive(w, 8, 65, 4, rail_asc_east));      // missing ascending east block
    world::set_block(w, 9, 65, 4, blocks::STONE);
    assert(world::can_survive(w, 8, 65, 4, rail_asc_east));

    // 3. Carpets (any non-air block below)
    world::set_block(w, 12, 64, 4, blocks::WATER);
    assert(world::can_survive(w, 12, 65, 4, red_carpet));
    world::set_block(w, 12, 64, 4, blocks::GLASS);
    assert(world::can_survive(w, 12, 65, 4, red_carpet));
    world::set_block(w, 12, 64, 4, blocks::AIR);
    assert(!world::can_survive(w, 12, 65, 4, red_carpet));

    // 4. Signs & Banners
    world::set_block(w, 16, 64, 4, blocks::STONE);
    assert(world::can_survive(w, 16, 65, 4, oak_sign));
    assert(world::can_survive(w, 17, 64, 4, oak_wall_sign_east));
    assert(world::can_survive(w, 16, 63, 4, oak_hanging_sign));
    assert(world::can_survive(w, 16, 65, 4, white_banner));
    assert(world::can_survive(w, 17, 64, 4, white_wall_banner_east));
    world::set_block(w, 16, 64, 4, blocks::AIR);
    assert(!world::can_survive(w, 16, 65, 4, oak_sign));
    assert(!world::can_survive(w, 17, 64, 4, oak_wall_sign_east));
    assert(!world::can_survive(w, 16, 63, 4, oak_hanging_sign));
    assert(!world::can_survive(w, 16, 65, 4, white_banner));
    assert(!world::can_survive(w, 17, 64, 4, white_wall_banner_east));
}

fn test_can_survive_redstone_buttons_levers_ladders_plants_snow() {
    var w = world::World {};
    init_test_world(w, 1005);

    let repeater = must_block("minecraft:repeater");
    let comparator = must_block("minecraft:comparator");
    let lever_floor = must_state("minecraft:lever[face=floor,facing=north,powered=false]");
    let lever_ceil = must_state("minecraft:lever[face=ceiling,facing=north,powered=false]");
    let button_wall_east = must_state("minecraft:stone_button[face=wall,facing=east,powered=false]");
    let ladder_east = must_state("minecraft:ladder[facing=east,waterlogged=false]");
    let oak_sapling = must_block("minecraft:oak_sapling");
    let poppy = must_block("minecraft:poppy");
    let sunflower_lo = must_state("minecraft:sunflower[half=lower]");
    let sunflower_hi = must_state("minecraft:sunflower[half=upper]");
    let packed_ice = must_block("minecraft:packed_ice");
    let honey_block = must_block("minecraft:honey_block");
    let snow_1 = must_state("minecraft:snow[layers=1]");
    let snow_8 = must_state("minecraft:snow[layers=8]");
    let slab_bot = must_state("minecraft:stone_slab[type=bottom,waterlogged=false]");

    // 5. Redstone dust, repeaters, comparators
    world::set_block(w, 4, 64, 12, blocks::STONE);
    assert(world::can_survive(w, 4, 65, 12, blocks::REDSTONE_WIRE));
    assert(world::can_survive(w, 4, 65, 12, repeater));
    assert(world::can_survive(w, 4, 65, 12, comparator));
    world::set_block(w, 4, 64, 12, slab_bot);
    assert(!world::can_survive(w, 4, 65, 12, blocks::REDSTONE_WIRE));
    assert(!world::can_survive(w, 4, 65, 12, repeater));
    assert(!world::can_survive(w, 4, 65, 12, comparator));

    // 6. Buttons, levers, ladders
    world::set_block(w, 8, 64, 12, blocks::STONE);
    assert(world::can_survive(w, 8, 65, 12, lever_floor));
    assert(world::can_survive(w, 8, 63, 12, lever_ceil));
    assert(world::can_survive(w, 9, 64, 12, button_wall_east));
    assert(world::can_survive(w, 9, 64, 12, ladder_east));
    world::set_block(w, 8, 64, 12, blocks::GLASS);
    assert(!world::can_survive(w, 8, 65, 12, lever_floor));
    assert(!world::can_survive(w, 8, 63, 12, lever_ceil));
    assert(!world::can_survive(w, 9, 64, 12, button_wall_east));
    assert(!world::can_survive(w, 9, 64, 12, ladder_east));

    // 7. Crops, saplings, flowers (including double plant)
    world::set_block(w, 12, 64, 12, blocks::FARMLAND);
    assert(world::can_survive(w, 12, 65, 12, blocks::WHEAT));
    world::set_block(w, 12, 64, 12, blocks::DIRT);
    assert(!world::can_survive(w, 12, 65, 12, blocks::WHEAT));
    assert(world::can_survive(w, 12, 65, 12, oak_sapling));
    assert(world::can_survive(w, 12, 65, 12, poppy));
    world::set_block(w, 12, 65, 12, sunflower_lo);
    assert(world::can_survive(w, 12, 66, 12, sunflower_hi));
    world::set_block(w, 12, 64, 12, blocks::STONE);
    assert(!world::can_survive(w, 12, 65, 12, oak_sapling));
    assert(!world::can_survive(w, 12, 65, 12, poppy));

    // 8. Sugar cane (needs water adjacent to base block or sugar cane below)
    world::set_block(w, 16, 64, 12, blocks::SAND);
    assert(!world::can_survive(w, 16, 65, 12, blocks::SUGAR_CANE));
    world::set_block(w, 17, 64, 12, blocks::WATER);
    assert(world::can_survive(w, 16, 65, 12, blocks::SUGAR_CANE));
    world::set_block(w, 16, 65, 12, blocks::SUGAR_CANE);
    assert(world::can_survive(w, 16, 66, 12, blocks::SUGAR_CANE));

    // 9. Cactus (needs sand/cactus below and no solid/lava/cactus horizontal neighbor)
    world::set_block(w, 20, 64, 12, blocks::SAND);
    assert(world::can_survive(w, 20, 65, 12, blocks::CACTUS));
    world::set_block(w, 21, 65, 12, blocks::STONE);
    assert(!world::can_survive(w, 20, 65, 12, blocks::CACTUS));
    world::set_block(w, 21, 65, 12, blocks::AIR);
    assert(world::can_survive(w, 20, 65, 12, blocks::CACTUS));

    // 10. Snow layers
    world::set_block(w, 24, 64, 12, blocks::STONE);
    assert(world::can_survive(w, 24, 65, 12, snow_1));
    world::set_block(w, 24, 64, 12, honey_block);
    assert(world::can_survive(w, 24, 65, 12, snow_1));
    world::set_block(w, 24, 64, 12, snow_8);
    assert(world::can_survive(w, 24, 65, 12, snow_1));
    world::set_block(w, 24, 64, 12, blocks::ICE);
    assert(!world::can_survive(w, 24, 65, 12, snow_1));
    world::set_block(w, 24, 64, 12, packed_ice);
    assert(!world::can_survive(w, 24, 65, 12, snow_1));
}

fn test_cascading_survival_break_vanilla_order() {
    var w = world::World {};
    init_test_world(w, 1006);

    let wall_torch_west = must_state("minecraft:wall_torch[facing=west]");
    let wall_torch_east = must_state("minecraft:wall_torch[facing=east]");
    let wall_torch_north = must_state("minecraft:wall_torch[facing=north]");
    let wall_torch_south = must_state("minecraft:wall_torch[facing=south]");

    // Surround stone at (10, 64, 10) with torches on WEST, EAST, UP, NORTH, SOUTH
    world::set_block(w, 10, 64, 10, blocks::STONE);
    world::set_block(w, 9, 64, 10, wall_torch_west);
    world::set_block(w, 11, 64, 10, wall_torch_east);
    world::set_block(w, 10, 65, 10, blocks::TORCH);
    world::set_block(w, 10, 64, 9, wall_torch_north);
    world::set_block(w, 10, 64, 11, wall_torch_south);

    // Remove center stone
    world::set_block(w, 10, 64, 10, blocks::AIR);

    // Check find_unsupported_neighbors_dim returns them in exact WEST, EAST, UP, NORTH, SOUTH order
    var unsup: world::NeighborPos[>..] = [];
    let cnt = world::find_unsupported_neighbors_dim(w, world::DIM_OVERWORLD, 10, 64, 10, unsup);
    assert(cnt == 5);
    assert(unsup[0].dir == world::NEIGHBOR_DIR_WEST);
    assert(unsup[1].dir == world::NEIGHBOR_DIR_EAST);
    assert(unsup[2].dir == world::NEIGHBOR_DIR_UP);
    assert(unsup[3].dir == world::NEIGHBOR_DIR_NORTH);
    assert(unsup[4].dir == world::NEIGHBOR_DIR_SOUTH);

    let broken = world::break_unsupported_neighbors(w, 10, 64, 10, 64);
    assert(broken == 5);
    assert(world::get_block(w, 9, 64, 10) == blocks::AIR);
    assert(world::get_block(w, 11, 64, 10) == blocks::AIR);
    assert(world::get_block(w, 10, 65, 10) == blocks::AIR);
    assert(world::get_block(w, 10, 64, 9) == blocks::AIR);
    assert(world::get_block(w, 10, 64, 11) == blocks::AIR);

    // 3-tall cactus column: breaking sand below cascades up all 3 cactus blocks
    world::set_block(w, 20, 64, 20, blocks::SAND);
    world::set_block(w, 20, 65, 20, blocks::CACTUS);
    world::set_block(w, 20, 66, 20, blocks::CACTUS);
    world::set_block(w, 20, 67, 20, blocks::CACTUS);
    world::set_block(w, 20, 64, 20, blocks::AIR);
    let cactus_broken = world::break_unsupported_neighbors(w, 20, 64, 20, 64);
    assert(cactus_broken == 3);
    assert(world::get_block(w, 20, 65, 20) == blocks::AIR);
    assert(world::get_block(w, 20, 66, 20) == blocks::AIR);
    assert(world::get_block(w, 20, 67, 20) == blocks::AIR);
}

fn test_fire_tick_scheduling_and_drain() {
    var w = world::World {};
    init_test_world(w, 1007);

    // Clear any leftover module-level due fire ticks from earlier tests
    var drain_init: world::ScheduledTick[>..] = [];
    world::drain_due_fire(w, drain_init);

    let fire_id = must_block("minecraft:fire");
    world::set_block(w, 6, 64, 6, blocks::NETHERRACK);
    world::set_block(w, 6, 65, 6, fire_id);

    // Placing normal fire must schedule TICK_KIND_FIRE with delay in 30..39
    assert(world::has_scheduled_tick(w, world::DIM_OVERWORLD, 6, 65, 6, world::TICK_KIND_FIRE));

    // Advance 29 ticks -> must not be due yet
    for _ in 29 {
        world::tick(w);
    }
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_fire(w, due);
    assert(due.len == 0);

    // Advance up to 11 more ticks (total 40) -> must fire exactly once in 30..39
    var fired_at: i64 = -1;
    for _ in 11 {
        world::tick(w);
        due.clear();
        world::drain_due_fire(w, due);
        if due.len > 0 {
            assert(due.len == 1);
            assert(due[0].dim == world::DIM_OVERWORLD && due[0].x == 6 && due[0].y == 65 && due[0].z == 6);
            assert(due[0].kind == world::TICK_KIND_FIRE);
            fired_at = w.age;
            break;
        }
    }
    assert(fired_at >= 30 && fired_at <= 39);

    // ICR-W13-P04-04: silent age increment (normal fire -> normal fire via set_block_dim_raw)
    // must NOT enqueue a duplicate TICK_KIND_FIRE tick.
    assert(!world::has_scheduled_tick(w, world::DIM_OVERWORLD, 6, 65, 6, world::TICK_KIND_FIRE));
    let fire_age1 = must_state("minecraft:fire[age=1,east=false,north=false,south=false,up=false,west=false]");
    assert(world::set_block_dim_raw(w, world::DIM_OVERWORLD, 6, 65, 6, fire_age1));
    assert(!world::has_scheduled_tick(w, world::DIM_OVERWORLD, 6, 65, 6, world::TICK_KIND_FIRE));
}

fn test_set_block_observer_and_support_cascade() {
    var w = world::World {};
    init_test_world(w, 1008);

    // 1. set_block automatically triggers adjacent watching observer
    let obs_west = must_state("minecraft:observer[facing=west,powered=false]");
    world::set_block(w, 30, 64, 4, obs_west);
    assert(!world::has_scheduled_tick(w, world::DIM_OVERWORLD, 30, 64, 4, world::TICK_KIND_REDSTONE));
    world::set_block(w, 29, 64, 4, blocks::STONE);
    assert(world::has_scheduled_tick(w, world::DIM_OVERWORLD, 30, 64, 4, world::TICK_KIND_REDSTONE));

    // 2. set_block + tick automatically cascades support breaks (torch, cactus-next-to-stone, snow-on-ice)
    world::set_block(w, 4, 64, 4, blocks::STONE);
    world::set_block(w, 4, 65, 4, blocks::TORCH);
    world::set_block(w, 4, 64, 4, blocks::AIR);
    world::tick(w);
    assert(world::get_block(w, 4, 65, 4) == blocks::AIR);

    world::set_block(w, 36, 63, 4, blocks::SAND);
    world::set_block(w, 36, 64, 4, blocks::CACTUS);
    world::set_block(w, 37, 64, 4, blocks::STONE);
    world::tick(w);
    assert(world::get_block(w, 36, 64, 4) == blocks::AIR);

    let snow_2 = must_state("minecraft:snow[layers=2]");
    world::set_block(w, 44, 64, 4, blocks::STONE);
    world::set_block(w, 44, 65, 4, snow_2);
    world::set_block(w, 44, 64, 4, blocks::ICE);
    world::tick(w);
    assert(world::get_block(w, 44, 65, 4) == blocks::AIR);
}

fn test_fence_updates_against_stair_faces() {
    var w = world::World {};
    init_test_world(w, 1009);

    let isolated = must_state("minecraft:oak_fence[east=false,north=false,south=false,waterlogged=false,west=false]");
    let connected_east = must_state("minecraft:oak_fence[east=true,north=false,south=false,waterlogged=false,west=false]");
    let connected_north = must_state("minecraft:oak_fence[east=false,north=true,south=false,waterlogged=false,west=false]");
    let stair_front = must_state("minecraft:oak_stairs[facing=east,half=bottom,shape=straight,waterlogged=false]");
    let stair_back = must_state("minecraft:oak_stairs[facing=west,half=bottom,shape=straight,waterlogged=false]");
    let stair_back_top = must_state("minecraft:oak_stairs[facing=west,half=top,shape=straight,waterlogged=false]");
    let stair_side = must_state("minecraft:oak_stairs[facing=north,half=bottom,shape=straight,waterlogged=false]");
    let stair_inner_left_hit = must_state("minecraft:oak_stairs[facing=north,half=bottom,shape=inner_left,waterlogged=false]");
    let stair_inner_right_miss = must_state("minecraft:oak_stairs[facing=north,half=bottom,shape=inner_right,waterlogged=false]");
    let stair_inner_right_hit = must_state("minecraft:oak_stairs[facing=south,half=top,shape=inner_right,waterlogged=false]");
    let stair_outer_left = must_state("minecraft:oak_stairs[facing=west,half=bottom,shape=outer_left,waterlogged=false]");
    let stair_outer_right = must_state("minecraft:oak_stairs[facing=west,half=top,shape=outer_right,waterlogged=false]");
    let stair_south_back = must_state("minecraft:oak_stairs[facing=south,half=bottom,shape=straight,waterlogged=false]");
    let slab_bottom = must_state("minecraft:stone_slab[type=bottom,waterlogged=false]");
    let slab_top = must_state("minecraft:stone_slab[type=top,waterlogged=false]");
    let slab_double = must_state("minecraft:stone_slab[type=double,waterlogged=false]");

    // Live Java 26.3 block-state observations with the neighbor east of the fence (touching face = WEST).
    world::set_block(w, 8, 161, 7, isolated);
    world::set_block(w, 9, 161, 7, stair_front);
    assert(world::get_block(w, 8, 161, 7) == isolated);
    world::set_block(w, 9, 161, 7, stair_side);
    assert(world::get_block(w, 8, 161, 7) == isolated);
    world::set_block(w, 9, 161, 7, stair_back);
    assert(world::get_block(w, 8, 161, 7) == connected_east);
    world::set_block(w, 9, 161, 7, stair_back_top);
    assert(world::get_block(w, 8, 161, 7) == connected_east);
    world::set_block(w, 9, 161, 7, stair_inner_left_hit);
    assert(world::get_block(w, 8, 161, 7) == connected_east);
    world::set_block(w, 9, 161, 7, stair_inner_right_miss);
    assert(world::get_block(w, 8, 161, 7) == isolated);
    world::set_block(w, 9, 161, 7, stair_inner_right_hit);
    assert(world::get_block(w, 8, 161, 7) == connected_east);
    world::set_block(w, 9, 161, 7, stair_outer_left);
    assert(world::get_block(w, 8, 161, 7) == isolated);
    world::set_block(w, 9, 161, 7, stair_outer_right);
    assert(world::get_block(w, 8, 161, 7) == isolated);
    world::set_block(w, 9, 161, 7, slab_bottom);
    assert(world::get_block(w, 8, 161, 7) == isolated);
    world::set_block(w, 9, 161, 7, slab_top);
    assert(world::get_block(w, 8, 161, 7) == isolated);
    world::set_block(w, 9, 161, 7, slab_double);
    assert(world::get_block(w, 8, 161, 7) == connected_east);
    world::set_block(w, 9, 161, 7, must_block("minecraft:honey_block"));
    assert(world::get_block(w, 8, 161, 7) == isolated);
    world::set_block(w, 9, 161, 7, blocks::AIR);
    assert(world::get_block(w, 8, 161, 7) == isolated);

    // North neighbor (touching face = SOUTH): straight stair facing south connects north.
    world::set_block(w, 8, 161, 6, stair_south_back);
    assert(world::get_block(w, 8, 161, 7) == connected_north);
    world::set_block(w, 8, 161, 6, blocks::AIR);
    assert(world::get_block(w, 8, 161, 7) == isolated);

    // Same directional sturdy-face contract applies to panes/bars and walls (IronBarsBlock / WallBlock).
    let pane_iso = must_state("minecraft:glass_pane[east=false,north=false,south=false,waterlogged=false,west=false]");
    let pane_east = must_state("minecraft:glass_pane[east=true,north=false,south=false,waterlogged=false,west=false]");
    world::set_block(w, 12, 161, 7, pane_iso);
    world::set_block(w, 13, 161, 7, stair_front);
    assert(world::get_block(w, 12, 161, 7) == pane_iso);
    world::set_block(w, 13, 161, 7, stair_back);
    assert(world::get_block(w, 12, 161, 7) == pane_east);

    let wall_iso = must_state("minecraft:cobblestone_wall[east=none,north=none,south=none,up=true,waterlogged=false,west=none]");
    let wall_east = must_state("minecraft:cobblestone_wall[east=low,north=none,south=none,up=true,waterlogged=false,west=none]");
    world::set_block(w, 16, 161, 7, wall_iso);
    world::set_block(w, 17, 161, 7, stair_front);
    assert(world::get_block(w, 16, 161, 7) == wall_iso);
    world::set_block(w, 17, 161, 7, stair_back);
    assert(world::get_block(w, 16, 161, 7) == wall_east);
}

fn main() {
    test_tick_priority_and_pq_fifo_dedup();
    test_world_scheduler_fifo_and_priority();
    test_neighbor_update_order();
    test_observer_two_tick_pulse();
    test_can_survive_torches_rails_carpets_signs_banners();
    test_can_survive_redstone_buttons_levers_ladders_plants_snow();
    test_cascading_survival_break_vanilla_order();
    test_fire_tick_scheduling_and_drain();
    test_set_block_observer_and_support_cascade();
    test_fence_updates_against_stair_faces();
    print("[PASS] test_bp7_support\n");
}
