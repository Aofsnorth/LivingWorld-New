// Deterministic parity tests for Area 04:
// Falling blocks, fluids, fire, random ticks, support cascade, and Wilderness Bound 26.3 blocks.
import std;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.world.chunk;
import lw.world.weather;
import lw.world.world;
import lw.world.terrain;
import lw.world.worldgen.carver;
import lw.world.fire;
import lw.world.fluid;
import lw.world.randomticks;
import lw.world.crack;
import lw.entity.drops;
import lw.entity.falling;

fn advance_fluid_ticks(w: world::World&, n: i32) {
    for _ in n {
        world::tick(w);
        let _ = fluid::tick_scheduled(w);
    }
}

fn init_superflat_world(w: world::World&, seed: i64) {
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, seed);
    let _ = world::ensure_chunk(w, 0, 0);
    let _ = world::ensure_chunk(w, 1, 0);
    let _ = world::ensure_chunk(w, 0, 1);
    let _ = world::ensure_chunk(w, 1, 1);
}

fn test_falling_blocks_parity() {
    let red_sand = blocks::id_by_name("minecraft:red_sand");
    let white_powder = blocks::id_by_name("minecraft:white_concrete_powder");
    let white_concrete = blocks::id_by_name("minecraft:white_concrete");
    let anvil_n = blocks::id_by_state_str("minecraft:anvil[facing=north]") as u16;
    let anvil_e = blocks::id_by_state_str("minecraft:anvil[facing=east]") as u16;
    let dragon_egg = blocks::id_by_name("minecraft:dragon_egg");

    assert(blocks::has_gravity(blocks::SAND));
    assert(blocks::has_gravity(red_sand));
    assert(blocks::has_gravity(blocks::GRAVEL));
    assert(blocks::has_gravity(anvil_n));
    assert(blocks::has_gravity(white_powder));
    assert(blocks::has_gravity(dragon_egg));

    // 1. 20Hz gravity arc (vy -= 0.04, drag 0.98) and solid landing
    var w = world::World {};
    init_superflat_world(w, 101);
    w.falling_entities_enabled = true;
    var fstore = falling::Store {};
    var dstore = drops::Store {};
    world::set_block(w, 4, -56, 4, red_sand);
    for _ in 3 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
    }
    assert(falling::active_count(fstore) == 1);
    assert(world::get_block(w, 4, -56, 4) == blocks::AIR);
    falling::tick_world(fstore, w, dstore);
    assert(falling::active_count(fstore) == 1);
    assert(fstore.blocks[0].y < -56.0 && fstore.blocks[0].vy < 0.0);
    for _ in 40 {
        falling::tick_world(fstore, w, dstore);
    }
    assert(falling::active_count(fstore) == 0);
    assert(world::get_block(w, 4, -60, 4) == red_sand);

    // 2. Break into item drop when landing on torch
    world::set_block(w, 6, -60, 4, blocks::TORCH);
    world::set_block(w, 6, -56, 4, blocks::SAND);
    for _ in 40 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(falling::active_count(fstore) == 0);
    assert(world::get_block(w, 6, -60, 4) == blocks::TORCH);
    assert(world::get_block(w, 6, -59, 4) == blocks::AIR);
    assert(dstore.items.len >= 1);

    // 3. Break into item drop when landing on bottom slab
    let bottom_slab = blocks::id_by_state_str("minecraft:stone_slab[type=bottom,waterlogged=false]");
    assert(bottom_slab >= 0);
    let drops_before_slab = dstore.items.len;
    world::set_block(w, 8, -60, 4, bottom_slab as u16);
    world::set_block(w, 8, -56, 4, blocks::GRAVEL);
    for _ in 40 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(world::get_block(w, 8, -59, 4) == blocks::AIR);
    assert(dstore.items.len > drops_before_slab);

    // 4. Concrete powder solidifies to concrete AT the water's Y level (not 1 block above)
    world::set_block(w, 10, -60, 4, blocks::WATER);
    world::set_block(w, 10, -56, 4, white_powder);
    for _ in 40 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(falling::active_count(fstore) == 0);
    assert(world::get_block(w, 10, -60, 4) == white_concrete);
    assert(world::get_block(w, 10, -59, 4) == blocks::AIR);

    // 4b. Concrete powder placed directly above water falls INTO water instead of hardening in mid-air
    world::set_block(w, 11, -60, 4, blocks::WATER);
    world::set_block(w, 11, -59, 4, white_powder);
    for _ in 15 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(world::get_block(w, 11, -60, 4) == white_concrete);
    assert(world::get_block(w, 11, -59, 4) == blocks::AIR);

    // 4b2. Concrete powder landing on dry stone whose horizontal neighbor is water must NOT falsely harden
    world::set_block(w, 18, -60, 4, blocks::STONE);
    world::set_block(w, 19, -60, 4, blocks::WATER);
    world::set_block(w, 18, -57, 4, white_powder);
    for _ in 40 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(falling::active_count(fstore) == 0);
    assert(world::get_block(w, 18, -59, 4) == white_powder);

    // 4b3. Falling sand shatters into an item drop on mud (14/16 collision height, same as soul_sand)
    let mud_id = blocks::id_by_name("minecraft:mud");
    assert(mud_id != 0);
    let drops_before_mud = dstore.items.len;
    world::set_block(w, 20, -60, 4, mud_id);
    world::set_block(w, 20, -57, 4, blocks::SAND);
    for _ in 40 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(world::get_block(w, 20, -59, 4) == blocks::AIR);
    assert(dstore.items.len > drops_before_mud);

    // 4c. Gravel falling onto a torch ALWAYS drops gravel (never flint)
    let gravel_item = item::id_by_name("minecraft:gravel");
    assert(gravel_item != 0);
    let drops_before_gravel_torch = dstore.items.len;
    world::set_block(w, 14, -60, 4, blocks::TORCH);
    for _ in 20 {
        world::set_block(w, 14, -58, 4, blocks::GRAVEL);
        for _ in 25 {
            world::tick(w);
            let _ = falling::spawn_due_from_world(fstore, w);
            falling::tick_world(fstore, w, dstore);
        }
    }
    assert(dstore.items.len > drops_before_gravel_torch);
    for di in drops_before_gravel_torch..dstore.items.len {
        assert(dstore.items[di].stack.item_id == gravel_item);
    }

    // 4d. High-velocity falling block (40-block drop) does NOT tunnel through a 1-block-thick floor
    world::set_block(w, 16, -20, 4, blocks::STONE);
    world::set_block(w, 16, 20, 4, blocks::SAND);
    for _ in 80 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(falling::active_count(fstore) == 0);
    assert(world::get_block(w, 16, -19, 4) == blocks::SAND);
    assert(world::get_block(w, 16, -20, 4) == blocks::STONE);

    // 5. Anvil fall damage formula & degradation state machine
    assert(falling::anvil_fall_damage(blocks::SAND, 10.0) == 0.0);
    assert(falling::anvil_fall_damage(anvil_n, 1.0) == 0.0);
    assert(falling::anvil_fall_damage(anvil_n, 2.0) == 2.0);
    assert(falling::anvil_fall_damage(anvil_n, 6.0) == 10.0);
    assert(falling::anvil_fall_damage(anvil_n, 30.0) == 40.0);
    assert(falling::anvil_degrade_chance_pct(blocks::SAND, 10.0) == 0);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 1.0) == 0);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 2.0) == 10);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 6.0) == 30);

    let chipped_e, ok1 = falling::degrade_anvil_state(anvil_e);
    assert(ok1 && chipped_e == (blocks::id_by_state_str("minecraft:chipped_anvil[facing=east]") as u16));
    let damaged_e, ok2 = falling::degrade_anvil_state(chipped_e);
    assert(ok2 && damaged_e == (blocks::id_by_state_str("minecraft:damaged_anvil[facing=east]") as u16));
    let destroyed, ok3 = falling::degrade_anvil_state(damaged_e);
    assert(!ok3 && destroyed == blocks::AIR);

    // Live anvil drop records exact fall distance and impact damage
    world::set_block(w, 12, -54, 4, anvil_n);
    for _ in 50 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    var impacts: falling::AnvilImpact[>..] = [];
    falling::drain_anvil_impacts(fstore, impacts);
    assert(impacts.len == 1);
    assert(impacts[0].x == 12 && impacts[0].y == -60 && impacts[0].z == 4);
    assert(impacts[0].fall_distance == 6.0 && impacts[0].damage == 10.0);

    // 6. Cross-dimension falling block (dragon_egg in End)
    let _ = world::ensure_chunk_dim(w, world::DIM_END, 0, 0);
    world::set_block_dim(w, world::DIM_END, 4, 50, 4, blocks::END_STONE);
    world::set_block_dim(w, world::DIM_END, 4, 51, 4, blocks::AIR);
    world::set_block_dim(w, world::DIM_END, 4, 52, 4, blocks::AIR);
    world::set_block_dim(w, world::DIM_END, 4, 53, 4, dragon_egg);
    for _ in 30 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(world::get_block_dim(w, world::DIM_END, 4, 51, 4) == dragon_egg);
}

fn test_fluid_flow_and_washing() {
    var w = world::World {};
    init_superflat_world(w, 202);

    // 1. Water washes away torch, wheat, redstone_wire, and rail (while stone blocks flow)
    let rail_id = blocks::id_by_name("minecraft:rail");
    world::set_block(w, 5, -60, 4, blocks::TORCH);
    world::set_block(w, 6, -60, 4, blocks::WHEAT);
    world::set_block(w, 7, -60, 4, blocks::REDSTONE_WIRE);
    world::set_block(w, 8, -60, 4, rail_id);
    world::set_block(w, 9, -60, 4, blocks::STONE);
    // Channel walls so flow stays clean
    for x in 4..10 {
        world::set_block(w, x as i32, -60, 3, blocks::STONE);
        world::set_block(w, x as i32, -60, 5, blocks::STONE);
    }
    world::set_block(w, 3, -60, 4, blocks::STONE);
    world::set_block(w, 4, -60, 4, blocks::WATER);
    advance_fluid_ticks(w, 40);

    assert(world::get_block(w, 5, -60, 4) == blocks::WATER + 1);
    assert(world::get_block(w, 6, -60, 4) == blocks::WATER + 2);
    assert(world::get_block(w, 7, -60, 4) == blocks::WATER + 3);
    assert(world::get_block(w, 8, -60, 4) == blocks::WATER + 4);
    assert(world::get_block(w, 9, -60, 4) == blocks::STONE);

    // 2. Infinite water source (2 adjacent sources over solid)
    world::set_block(w, 4, -60, 12, blocks::WATER);
    world::set_block(w, 6, -60, 12, blocks::WATER);
    advance_fluid_ticks(w, 20);
    assert(world::get_block(w, 5, -60, 12) == blocks::WATER);

    // 3. Lava + water -> obsidian, cobblestone, stone
    world::set_block(w, 14, -60, 12, blocks::LAVA);
    world::set_block(w, 14, -59, 12, blocks::WATER);
    advance_fluid_ticks(w, 10);
    assert(world::get_block(w, 14, -60, 12) == blocks::OBSIDIAN);

    world::set_block(w, 18, -60, 12, blocks::LAVA + 2);
    world::set_block(w, 18, -59, 12, blocks::WATER);
    advance_fluid_ticks(w, 10);
    assert(world::get_block(w, 18, -60, 12) == blocks::COBBLESTONE);

    world::set_block(w, 22, -60, 12, blocks::WATER);
    world::set_block(w, 22, -59, 12, blocks::LAVA);
    advance_fluid_ticks(w, 35);
    assert(world::get_block(w, 22, -60, 12) == blocks::STONE);
}

fn test_fire_and_random_ticks() {
    var w = world::World {};
    init_superflat_world(w, 303);
    var r = rng { 4242 };

    // 1. Fire spread, burnout, infiniburn on netherrack, and rain extinguish
    // Vanilla Java 26.3: fire ticks exclusively via scheduled TICK_KIND_FIRE (not random ticks).
    let fire_id = blocks::id_by_name("minecraft:fire");
    assert(fire_id != blocks::AIR);

    // Random ticks must NOT tick or spread fire (ICR-W13-P04-03)
    world::set_block(w, 4, 3, 4, blocks::OAK_PLANKS);
    world::set_block(w, 5, 3, 4, blocks::OAK_PLANKS);
    world::set_block(w, 4, 4, 4, fire_id);
    for _ in 20 {
        randomticks::tick_block(w, r, 4, 4, 4);
    }
    assert(world::get_block(w, 4, 4, 4) == fire_id);
    assert(world::get_block(w, 5, 4, 4) == blocks::AIR);
    assert(world::get_block(w, 5, 3, 4) == blocks::OAK_PLANKS);

    // Fire spreads onto adjacent oak_planks under vanilla Java 26.3 FireBlock scheduled-tick odds
    var jrng = fire::java_rng_from_seed(4242);
    let frules = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
    let empty_players: fire::PlayerPos[>..] = [];
    var ignited_tnt: fire::IgnitedTnt[>..] = [];
    var spread_ok = false;
    for _ in 200 {
        if world::get_block(w, 4, 3, 4) != blocks::OAK_PLANKS {
            world::set_block(w, 4, 3, 4, blocks::OAK_PLANKS);
        }
        if world::get_block(w, 4, 4, 4) == blocks::AIR {
            world::set_block(w, 4, 4, 4, fire_id);
        }
        let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 4, 4, 4, jrng, frules, empty_players, ignited_tnt);
        if fire::is_normal_fire(world::get_block(w, 5, 4, 4)) || world::get_block(w, 5, 3, 4) != blocks::OAK_PLANKS {
            spread_ok = true;
            break;
        }
    }
    assert(spread_ok);

    // Fire on netherrack does NOT burn out or extinguish in rain
    world::set_block(w, 8, 3, 4, blocks::NETHERRACK);
    world::set_block(w, 8, 4, 4, fire_id);
    weather::set_phase(w.weather_state, weather::Phase.Rain, 6000);
    for _ in 40 {
        let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 8, 4, 4, jrng, frules, empty_players, ignited_tnt);
    }
    assert(fire::is_normal_fire(world::get_block(w, 8, 4, 4)));

    // Sky-exposed fire on stone IS extinguished by rain (vanilla 0.2 + age*0.03 per tick)
    world::set_block(w, 10, 3, 4, blocks::STONE);
    world::set_block(w, 10, 4, 4, fire_id);
    for _ in 40 {
        if world::get_block(w, 10, 4, 4) == blocks::AIR { break; }
        let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 10, 4, 4, jrng, frules, empty_players, ignited_tnt);
    }
    assert(world::get_block(w, 10, 4, 4) == blocks::AIR);

    // Reset weather to Clear
    weather::set_phase(w.weather_state, weather::Phase.Clear, 6000);

    // 2. Farmland hydration/dehydration & crop growth with moisture + light >= 9
    world::set_block(w, 4, 3, 10, blocks::WATER);
    world::set_block(w, 5, 3, 10, blocks::FARMLAND); // moisture=0
    randomticks::tick_block(w, r, 5, 3, 10);
    assert(world::get_block(w, 5, 3, 10) == blocks::FARMLAND + 7); // hydrated!

    // Dry farmland steps down 7 -> 6 -> ... -> 0 -> DIRT
    world::set_block(w, 20, 3, 20, blocks::FARMLAND + 7);
    randomticks::tick_block(w, r, 20, 3, 20);
    assert(world::get_block(w, 20, 3, 20) == blocks::FARMLAND + 6);
    for _ in 7 {
        randomticks::tick_block(w, r, 20, 3, 20);
    }
    assert(world::get_block(w, 20, 3, 20) == blocks::DIRT);

    // Crops grow on hydrated farmland with skylight >= 9
    let carrots0 = blocks::id_by_name("minecraft:carrots");
    let potatoes0 = blocks::id_by_name("minecraft:potatoes");
    let beetroots0 = blocks::id_by_name("minecraft:beetroots");
    world::set_block(w, 5, 4, 10, blocks::WHEAT);
    world::set_block(w, 6, 3, 10, blocks::FARMLAND + 7);
    world::set_block(w, 6, 4, 10, carrots0);
    world::set_block(w, 7, 3, 10, blocks::FARMLAND + 7);
    world::set_block(w, 7, 4, 10, potatoes0);
    world::set_block(w, 8, 3, 10, blocks::FARMLAND + 7);
    world::set_block(w, 8, 4, 10, beetroots0);
    for _ in 25 {
        randomticks::tick_block(w, r, 5, 4, 10);
        randomticks::tick_block(w, r, 6, 4, 10);
        randomticks::tick_block(w, r, 7, 4, 10);
        randomticks::tick_block(w, r, 8, 4, 10);
    }
    assert(world::get_block(w, 5, 4, 10) != blocks::WHEAT);
    assert(world::get_block(w, 6, 4, 10) != carrots0);
    assert(world::get_block(w, 7, 4, 10) != potatoes0);
    assert(world::get_block(w, 8, 4, 10) != beetroots0);

    // 3. Sapling growth (poplar_sapling -> poplar_log trunk + orange_poplar_leaves canopy)
    let poplar_sap = blocks::id_by_name("minecraft:poplar_sapling");
    let poplar_log = blocks::id_by_name("minecraft:poplar_log");
    assert(poplar_sap != blocks::AIR && poplar_log != blocks::AIR);
    world::set_block(w, 16, -60, 16, poplar_sap);
    for _ in 80 {
        let cur = world::get_block(w, 16, -60, 16);
        if cur == poplar_log { break; }
        randomticks::tick_block(w, r, 16, -60, 16);
    }
    assert(world::get_block(w, 16, -60, 16) == poplar_log);
    assert(world::get_block(w, 16, -57, 16) == poplar_log);
    assert(world::get_block(w, 16, -61, 16) == blocks::DIRT);

    // 4. Leaf decay (persistent=false decays and drops saplings/sticks; persistent=true stays)
    let poplar_leaf_decay = blocks::id_by_state_str("minecraft:orange_poplar_leaves[distance=7,persistent=false,waterlogged=false]") as u16;
    let poplar_leaf_keep = blocks::id_by_state_str("minecraft:orange_poplar_leaves[distance=7,persistent=true,waterlogged=false]") as u16;
    let poplar_sap_item = item::id_by_name("minecraft:poplar_sapling");
    var ldrops: randomticks::LeafDrop[>..] = [];
    var got_poplar_sap = false;
    for _ in 120 {
        world::set_block(w, 24, 12, 24, poplar_leaf_decay);
        randomticks::tick_block_collect_drops(w, r, 24, 12, 24, ldrops);
        assert(world::get_block(w, 24, 12, 24) == blocks::AIR);
    }
    for d in ldrops {
        if d.item_id == poplar_sap_item { got_poplar_sap = true; }
    }
    assert(got_poplar_sap);

    world::set_block(w, 25, 12, 24, poplar_leaf_keep);
    randomticks::tick_block_collect_drops(w, r, 25, 12, 24, ldrops);
    assert(world::get_block(w, 25, 12, 24) == poplar_leaf_keep);

    // 4b. Vanilla leaf decay speed: notify_log_broken must NOT rapidly clear leaves via an accelerated queue
    for lx in 4 {
        for lz in 4 {
            world::set_block(w, 20 + (lx as i32), 14, 20 + (lz as i32), poplar_leaf_decay);
        }
    }
    randomticks::notify_log_broken(w, world::DIM_OVERWORLD, 21, 13, 21);
    for _ in 20 {
        randomticks::tick_world_collect_drops(w, r, randomticks::DEFAULT_RANDOM_TICK_SPEED, ldrops);
    }
    var remaining_leaves: i32 = 0;
    for lx in 4 {
        for lz in 4 {
            if world::get_block(w, 20 + (lx as i32), 14, 20 + (lz as i32)) == poplar_leaf_decay {
                remaining_leaves++;
            }
        }
    }
    // After 1 second (20 ticks) at randomTickSpeed=3, expected decay is ~1.5% (<1 of 16 leaves); most must remain
    assert(remaining_leaves >= 12);
    for lx in 4 {
        for lz in 4 {
            world::set_block(w, 20 + (lx as i32), 14, 20 + (lz as i32), blocks::AIR);
        }
    }

    // 5. Grass & Mycelium spread and death under opaque block
    world::set_block(w, 4, 3, 24, blocks::MYCELIUM);
    world::set_block(w, 5, 3, 24, blocks::DIRT);
    for _ in 30 {
        randomticks::tick_block(w, r, 4, 3, 24);
    }
    assert(world::get_block(w, 5, 3, 24) == blocks::MYCELIUM);
    // Place opaque stone above mycelium -> dies to DIRT
    world::set_block(w, 4, 4, 24, blocks::STONE);
    randomticks::tick_block(w, r, 4, 3, 24);
    assert(world::get_block(w, 4, 3, 24) == blocks::DIRT);

    // 6. Ice melt & cold-biome water freeze
    world::set_block(w, 12, 4, 24, blocks::ICE);
    world::set_block(w, 13, 4, 24, blocks::GLOWSTONE);
    randomticks::tick_block(w, r, 12, 4, 24);
    assert(world::get_block(w, 12, 4, 24) == blocks::WATER);

    let cold_biome = blocks::biome_id_by_name("minecraft:snowy_plains");
    let cidx = world::find_chunk(w, 1, 1);
    assert(cidx >= 0);
    chunk::set_biome_3d(w.chunks[cidx], 6, 4, 6, cold_biome);
    world::set_block(w, 22, 4, 22, blocks::WATER);
    world::set_block(w, 23, 4, 22, blocks::STONE); // shoreline edge
    randomticks::tick_block(w, r, 22, 4, 22);
    assert(world::get_block(w, 22, 4, 22) == blocks::ICE);

    // 7. Sugar cane & cactus growth (max height 3 + cactus crowding guard)
    world::set_block(w, 26, 3, 4, blocks::SAND);
    world::set_block(w, 26, 4, 4, blocks::SUGAR_CANE);
    for _ in 40 {
        randomticks::tick_block(w, r, 26, 4, 4);
        randomticks::tick_block(w, r, 26, 5, 4);
        randomticks::tick_block(w, r, 26, 6, 4);
    }
    assert(randomticks::is_sugar_cane_state(world::get_block(w, 26, 5, 4)));
    assert(randomticks::is_sugar_cane_state(world::get_block(w, 26, 6, 4)));
    assert(world::get_block(w, 26, 7, 4) == blocks::AIR);

    // Cactus crowded at Y=5 must NOT grow into Y=5
    world::set_block(w, 28, 3, 4, blocks::SAND);
    world::set_block(w, 28, 4, 4, blocks::CACTUS);
    world::set_block(w, 29, 5, 4, blocks::STONE);
    for _ in 30 {
        randomticks::tick_block(w, r, 28, 4, 4);
    }
    assert(world::get_block(w, 28, 5, 4) == blocks::AIR);
}

fn test_wilderness_bound_26_3_blocks_and_support() {
    let red_shrub = blocks::id_by_name("minecraft:red_shrub");
    let shelf_mush = blocks::id_by_state_str("minecraft:shelf_mushroom[age=0,facing=east]") as u16;
    let straw_bed = blocks::id_by_name("minecraft:straw_bed");
    let concrete_stairs = blocks::id_by_name("minecraft:white_concrete_stairs");
    let concrete_slab = blocks::id_by_name("minecraft:white_concrete_slab");
    let concrete_double = blocks::id_by_state_str("minecraft:white_concrete_slab[type=double,waterlogged=false]") as u16;
    let wool_stairs = blocks::id_by_name("minecraft:white_wool_stairs");
    let wool_slab = blocks::id_by_name("minecraft:white_wool_slab");
    let poplar_log = blocks::id_by_name("minecraft:poplar_log");
    let poplar_planks = blocks::id_by_name("minecraft:poplar_planks");
    let poplar_stairs = blocks::id_by_name("minecraft:poplar_stairs");
    let poplar_slab = blocks::id_by_name("minecraft:poplar_slab");
    let poplar_shelf = blocks::id_by_name("minecraft:poplar_shelf");
    let decorated_pot = blocks::id_by_name("minecraft:decorated_pot");

    // red_shrub: non-solid, transparent, instant-break, replaceable
    assert(!blocks::is_solid(red_shrub));
    assert(blocks::is_replaceable(red_shrub));
    assert(blocks::light_opacity(red_shrub) == 0);
    assert(blocks::hardness(red_shrub) == 0.0);

    // shelf_mushroom: non-solid, transparent, instant-break
    assert(!blocks::is_solid(shelf_mush));
    assert(blocks::light_opacity(shelf_mush) == 0);
    assert(blocks::hardness(shelf_mush) == 0.0);

    // straw_bed: solid, transparent, hardness 0.2
    assert(blocks::is_solid(straw_bed));
    assert(blocks::light_opacity(straw_bed) == 0);
    assert(blocks::hardness(straw_bed) > 0.19 && blocks::hardness(straw_bed) < 0.21);

    // *_concrete_stairs & *_concrete_slab: solid, hardness 1.8, pickaxe tier >= 1, opacity 0 (double=15)
    assert(blocks::is_solid(concrete_stairs));
    assert(blocks::light_opacity(concrete_stairs) == 0);
    assert(blocks::hardness(concrete_stairs) > 1.79 && blocks::hardness(concrete_stairs) < 1.81);
    assert(!blocks::can_harvest(concrete_stairs, blocks::ToolKind.None, 0));
    assert(blocks::can_harvest(concrete_stairs, blocks::ToolKind.Pickaxe, 1));

    assert(blocks::is_solid(concrete_slab));
    assert(blocks::light_opacity(concrete_slab) == 0);
    assert(blocks::light_opacity(concrete_double) == 15);
    assert(!blocks::can_harvest(concrete_slab, blocks::ToolKind.None, 0));
    assert(blocks::can_harvest(concrete_slab, blocks::ToolKind.Pickaxe, 1));

    // *_wool_stairs & *_wool_slab: solid, hardness 0.8, shears preferred, hand harvestable
    assert(blocks::is_solid(wool_stairs) && blocks::is_solid(wool_slab));
    assert(blocks::light_opacity(wool_stairs) == 0 && blocks::light_opacity(wool_slab) == 0);
    assert(blocks::hardness(wool_stairs) > 0.79 && blocks::hardness(wool_stairs) < 0.81);
    assert(blocks::can_harvest(wool_slab, blocks::ToolKind.None, 0));

    // poplar_* wood set
    assert(blocks::is_solid(poplar_log) && blocks::light_opacity(poplar_log) == 15);
    assert(blocks::is_solid(poplar_planks) && blocks::light_opacity(poplar_planks) == 15);
    assert(blocks::is_solid(poplar_stairs) && blocks::light_opacity(poplar_stairs) == 0);
    assert(blocks::is_solid(poplar_slab) && blocks::light_opacity(poplar_slab) == 0);
    assert(blocks::is_solid(poplar_shelf) && blocks::hardness(poplar_shelf) == 2.0);
    let ps_props = blocks::props(poplar_stairs);
    let is_axe = match ps_props.preferred_tool { Axe => true, _ => false };
    assert(is_axe);

    // decorated_pot: solid, transparent, instant-break
    assert(blocks::is_solid(decorated_pot));
    assert(blocks::light_opacity(decorated_pot) == 0);
    assert(blocks::hardness(decorated_pot) == 0.0);
    assert(blocks::can_harvest(decorated_pot, blocks::ToolKind.None, 0));

    // Support cascade for 26.3 red_shrub (floor) & shelf_mushroom (wall)
    var w = world::World {};
    init_superflat_world(w, 404);
    world::set_block(w, 6, 4, 6, blocks::STONE);
    world::set_block(w, 6, 5, 6, red_shrub);
    world::set_block(w, 6, 4, 6, blocks::AIR);
    var pop1: crack::PoppedBlock[>..] = [];
    let c1 = crack::cascade_support_break_collect(w, 6, 4, 6, pop1);
    assert(c1 == 1 && pop1[0].x == 6 && pop1[0].y == 5 && pop1[0].z == 6);
    assert(world::get_block(w, 6, 5, 6) == blocks::AIR);

    world::set_block(w, 10, 5, 6, blocks::OAK_LOG);
    world::set_block(w, 11, 5, 6, shelf_mush);
    world::set_block(w, 10, 5, 6, blocks::AIR);
    var pop2: crack::PoppedBlock[>..] = [];
    let c2 = crack::cascade_support_break_collect(w, 10, 5, 6, pop2);
    assert(c2 == 1 && pop2[0].x == 11 && pop2[0].y == 5 && pop2[0].z == 6);
    assert(world::get_block(w, 11, 5, 6) == blocks::AIR);
}

fn test_anvil_fall_damage_and_degrade_parity() {
    let anvil_n = blocks::id_by_state_str("minecraft:anvil[facing=north]") as u16;
    let anvil_s = blocks::id_by_state_str("minecraft:anvil[facing=south]") as u16;
    let anvil_e = blocks::id_by_state_str("minecraft:anvil[facing=east]") as u16;
    let anvil_w = blocks::id_by_state_str("minecraft:anvil[facing=west]") as u16;
    let chipped_n = blocks::id_by_state_str("minecraft:chipped_anvil[facing=north]") as u16;
    let chipped_s = blocks::id_by_state_str("minecraft:chipped_anvil[facing=south]") as u16;
    let chipped_e = blocks::id_by_state_str("minecraft:chipped_anvil[facing=east]") as u16;
    let chipped_w = blocks::id_by_state_str("minecraft:chipped_anvil[facing=west]") as u16;
    let damaged_n = blocks::id_by_state_str("minecraft:damaged_anvil[facing=north]") as u16;
    let damaged_s = blocks::id_by_state_str("minecraft:damaged_anvil[facing=south]") as u16;
    let damaged_e = blocks::id_by_state_str("minecraft:damaged_anvil[facing=east]") as u16;
    let damaged_w = blocks::id_by_state_str("minecraft:damaged_anvil[facing=west]") as u16;
    let anvil_item = item::id_by_name("minecraft:anvil");
    let chipped_item = item::id_by_name("minecraft:chipped_anvil");
    assert(anvil_item != 0 && chipped_item != 0);

    // 1. All 3 anvil tiers are recognized as anvils with gravity
    assert(falling::is_anvil(anvil_n) && falling::is_anvil(chipped_s) && falling::is_anvil(damaged_w));
    assert(!falling::is_anvil(blocks::AIR) && !falling::is_anvil(blocks::SAND) && !falling::is_anvil(blocks::STONE));
    assert(blocks::has_gravity(anvil_n) && blocks::has_gravity(chipped_s) && blocks::has_gravity(damaged_w));

    // 2. Fall height thresholds, fractional ceiling, and 40.0 damage cap (no overflow on extreme heights)
    assert(falling::anvil_fall_damage(blocks::AIR, 10.0) == 0.0);
    assert(falling::anvil_fall_damage(blocks::SAND, 10.0) == 0.0);
    assert(falling::anvil_fall_damage(anvil_n, -5.0) == 0.0);
    assert(falling::anvil_fall_damage(anvil_n, 0.0) == 0.0);
    assert(falling::anvil_fall_damage(anvil_n, 0.5) == 0.0);
    assert(falling::anvil_fall_damage(anvil_n, 1.0) == 0.0);
    assert(falling::anvil_fall_damage(anvil_n, 1.01) == 2.0);
    assert(falling::anvil_fall_damage(anvil_n, 1.5) == 2.0);
    assert(falling::anvil_fall_damage(anvil_n, 2.0) == 2.0);
    assert(falling::anvil_fall_damage(anvil_n, 2.01) == 4.0);
    assert(falling::anvil_fall_damage(anvil_n, 5.0) == 8.0);
    assert(falling::anvil_fall_damage(chipped_s, 5.0) == 8.0);
    assert(falling::anvil_fall_damage(damaged_w, 5.0) == 8.0);
    assert(falling::anvil_fall_damage(anvil_n, 20.0) == 38.0);
    assert(falling::anvil_fall_damage(anvil_n, 20.5) == 40.0);
    assert(falling::anvil_fall_damage(anvil_n, 21.0) == 40.0);
    assert(falling::anvil_fall_damage(anvil_n, 100.0) == 40.0);
    assert(falling::anvil_fall_damage(anvil_n, 1000000000.0) == 40.0);

    // 3. Java helmet 25% damage reduction (* 0.75) & durability loss max(1, floor(raw / 4))
    let md0, dl0 = falling::anvil_helmet_mitigation(0.0, true);
    assert(md0 == 0.0 && dl0 == 0);
    let md_neg, dl_neg = falling::anvil_helmet_mitigation(-4.0, true);
    assert(md_neg == 0.0 && dl_neg == 0);
    let md_no_helm, dl_no_helm = falling::anvil_helmet_mitigation(8.0, false);
    assert(md_no_helm == 8.0 && dl_no_helm == 0);
    let md_2, dl_2 = falling::anvil_helmet_mitigation(2.0, true);
    assert(md_2 == 1.5 && dl_2 == 1);
    let md_8, dl_8 = falling::anvil_helmet_mitigation(8.0, true);
    assert(md_8 == 6.0 && dl_8 == 2);
    let md_10, dl_10 = falling::anvil_helmet_mitigation(10.0, true);
    assert(md_10 == 7.5 && dl_10 == 2);
    let md_40, dl_40 = falling::anvil_helmet_mitigation(40.0, true);
    assert(md_40 == 30.0 && dl_40 == 10);

    // 4. Degrade probability thresholds & cap (5% + ceil(fall_distance - 1.0) * 5%, safe on extreme heights)
    assert(falling::anvil_degrade_chance_pct(blocks::SAND, 20.0) == 0);
    assert(falling::anvil_degrade_chance_pct(anvil_n, -2.0) == 0);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 0.0) == 0);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 1.0) == 0);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 1.01) == 10);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 2.0) == 10);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 5.0) == 25);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 6.0) == 30);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 19.0) == 95);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 19.01) == 100);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 20.0) == 100);
    assert(falling::anvil_degrade_chance_pct(anvil_n, 1000000000.0) == 100);
    assert(falling::anvil_degrade_chance(anvil_n, 1.0) == 0.0);
    assert(falling::anvil_degrade_chance(anvil_n, 5.0) == 0.25);
    assert(falling::anvil_degrade_chance(anvil_n, 20.0) == 1.0);

    // 5. Degrade state machine preserves all 4 facings (north, south, east, west) & non-anvil passthrough
    let anvils:   u16[4] = [anvil_n, anvil_s, anvil_e, anvil_w];
    let chippeds: u16[4] = [chipped_n, chipped_s, chipped_e, chipped_w];
    let damageds: u16[4] = [damaged_n, damaged_s, damaged_e, damaged_w];
    for i in 4 {
        let s1, ok1 = falling::degrade_anvil_state(anvils[i]);
        assert(ok1 && s1 == chippeds[i]);
        let s2, ok2 = falling::degrade_anvil_state(s1);
        assert(ok2 && s2 == damageds[i]);
        let s3, ok3 = falling::degrade_anvil_state(s2);
        assert(!ok3 && s3 == blocks::AIR);
    }
    let passthrough, ok_p = falling::degrade_anvil_state(blocks::SAND);
    assert(ok_p && passthrough == blocks::SAND);

    // 6. Live world anvil drops: 1-block safe fall, 20-block deterministic 100% degrade/shatter, 21-block cap
    var w = world::World {};
    init_superflat_world(w, 505);
    w.falling_entities_enabled = true;
    var fstore = falling::Store {};
    var dstore = drops::Store {};
    var impacts: falling::AnvilImpact[>..] = [];

    // 6a. 1-block fall (y=-59 -> land_y=-60, fall_dist=1.0): no damage, no degrade, no impact event
    world::set_block(w, 2, -59, 8, anvil_s);
    for _ in 30 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    falling::drain_anvil_impacts(fstore, impacts);
    assert(impacts.len == 0);
    assert(world::get_block(w, 2, -60, 8) == anvil_s);

    // 6b. 20-block fall (y=-40 -> land_y=-60, fall_dist=20.0, 100% degrade): anvil[south] -> chipped_anvil[south]
    world::set_block(w, 4, -40, 8, anvil_s);
    for _ in 70 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    impacts.clear();
    falling::drain_anvil_impacts(fstore, impacts);
    assert(impacts.len == 1);
    assert(impacts[0].fall_distance == 20.0 && impacts[0].damage == 38.0);
    assert(impacts[0].degraded && !impacts[0].destroyed);
    assert(world::get_block(w, 4, -60, 8) == chipped_s);

    // 6c. 20-block fall of chipped_anvil[west] -> damaged_anvil[west]
    world::set_block(w, 6, -40, 8, chipped_w);
    for _ in 70 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    impacts.clear();
    falling::drain_anvil_impacts(fstore, impacts);
    assert(impacts.len == 1 && impacts[0].degraded && !impacts[0].destroyed);
    assert(world::get_block(w, 6, -60, 8) == damaged_w);

    // 6d. 20-block fall of damaged_anvil[east] -> shattered completely (AIR, zero item drops)
    let drops_before_shatter = dstore.items.len;
    world::set_block(w, 8, -40, 8, damaged_e);
    for _ in 70 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    impacts.clear();
    falling::drain_anvil_impacts(fstore, impacts);
    assert(impacts.len == 1 && impacts[0].degraded && impacts[0].destroyed);
    assert(world::get_block(w, 8, -60, 8) == blocks::AIR);
    assert(dstore.items.len == drops_before_shatter);

    // 6e. 21-block fall (y=-39 -> land_y=-60, fall_dist=21.0): damage capped at 40.0
    world::set_block(w, 10, -39, 8, anvil_n);
    for _ in 75 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    impacts.clear();
    falling::drain_anvil_impacts(fstore, impacts);
    assert(impacts.len == 1 && impacts[0].fall_distance == 21.0 && impacts[0].damage == 40.0);

    // 7. Anvil landing on non-replaceable obstacle (torch) & partial solid support (bottom slab)
    // 7a. 1-block fall onto torch -> drops intact minecraft:anvil item
    let drops_t1 = dstore.items.len;
    world::set_block(w, 12, -60, 8, blocks::TORCH);
    world::set_block(w, 12, -59, 8, anvil_n);
    for _ in 30 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(world::get_block(w, 12, -60, 8) == blocks::TORCH);
    assert(dstore.items.len == drops_t1 + 1 && dstore.items[drops_t1].stack.item_id == anvil_item);

    // 7b. 20-block fall of anvil onto torch (100% degrade) -> drops minecraft:chipped_anvil item
    let drops_t2 = dstore.items.len;
    world::set_block(w, 14, -60, 8, blocks::TORCH);
    world::set_block(w, 14, -40, 8, anvil_n);
    for _ in 75 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(world::get_block(w, 14, -60, 8) == blocks::TORCH);
    assert(dstore.items.len == drops_t2 + 1 && dstore.items[drops_t2].stack.item_id == chipped_item);

    // 7c. 20-block fall of damaged_anvil onto torch (100% shatter) -> drops NOTHING
    let drops_t3 = dstore.items.len;
    world::set_block(w, 16, -60, 8, blocks::TORCH);
    world::set_block(w, 16, -40, 8, damaged_n);
    for _ in 75 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(world::get_block(w, 16, -60, 8) == blocks::TORCH);
    assert(dstore.items.len == drops_t3);

    // 7d. 20-block fall of anvil onto bottom slab (100% degrade) -> drops minecraft:chipped_anvil at sy + 0.5
    let bottom_slab = blocks::id_by_state_str("minecraft:stone_slab[type=bottom,waterlogged=false]") as u16;
    let drops_s1 = dstore.items.len;
    world::set_block(w, 18, -60, 8, bottom_slab);
    world::set_block(w, 18, -39, 8, anvil_n);
    for _ in 75 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, dstore);
    }
    assert(world::get_block(w, 18, -59, 8) == blocks::AIR);
    assert(dstore.items.len == drops_s1 + 1 && dstore.items[drops_s1].stack.item_id == chipped_item);
}

fn test_fire_target_humidity_border_parity() {
    // Vanilla Java 26.3 FireBlock.tick Step 8 evaluates humidity at the target cell (nx, ny, nz).
    // Across a Plains (chunk 0,0) / Jungle (chunk 1,0) border, fire at x=15 (Plains) spreading
    // into x=16 (Jungle) takes the humid penalty, whereas fire at x=16 (Jungle) spreading into
    // x=15 (Plains) does not.
    var w = world::World {};
    init_superflat_world(w, 26303);
    let c_plains = world::find_chunk_dim(w, world::DIM_OVERWORLD, 0, 0);
    let c_jungle = world::find_chunk_dim(w, world::DIM_OVERWORLD, 1, 0);
    assert(c_plains >= 0 && c_jungle >= 0);
    chunk::fill_biomes(w.chunks[c_plains], terrain::BIOME_PLAINS);
    chunk::fill_biomes(w.chunks[c_jungle], terrain::BIOME_JUNGLE);
    assert(!fire::is_humid_at(w, world::DIM_OVERWORLD, 15, 65, 8));
    assert(fire::is_humid_at(w, world::DIM_OVERWORLD, 16, 65, 8));

    let hay = blocks::id_by_name("minecraft:hay_block");
    let f0 = fire::fire_state_id(0, false, false, false, false, false);
    let rules = fire::FireRules { do_fire_tick: true, fire_spread_radius_around_player: -1 };
    var players: fire::PlayerPos[>..]  = [];
    var tnt_out: fire::IgnitedTnt[>..] = [];
    w.difficulty = 2;
    var plains_to_jungle: i32 = 0;
    var jungle_to_plains: i32 = 0;
    var r1 = fire::java_rng_from_seed(424242);
    var r2 = fire::java_rng_from_seed(424242);
    for _ in 200 {
        world::set_block(w, 15, 64, 8, blocks::NETHERRACK);
        world::set_block(w, 16, 64, 8, hay);
        world::set_block(w, 15, 65, 8, f0);
        world::set_block(w, 16, 65, 8, blocks::AIR);
        let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 15, 65, 8, r1, rules, players, tnt_out);
        if fire::is_normal_fire(world::get_block(w, 16, 65, 8)) { plains_to_jungle++; }

        world::set_block(w, 16, 64, 12, blocks::NETHERRACK);
        world::set_block(w, 15, 64, 12, hay);
        world::set_block(w, 16, 65, 12, f0);
        world::set_block(w, 15, 65, 12, blocks::AIR);
        let _ = fire::tick_fire_block(w, world::DIM_OVERWORLD, 16, 65, 12, r2, rules, players, tnt_out);
        if fire::is_normal_fire(world::get_block(w, 15, 65, 12)) { jungle_to_plains++; }
    }
    assert(jungle_to_plains > plains_to_jungle);
}

fn test_can_sleep_negative_daytime_regression() {
    var w = world::World {};
    init_superflat_world(w, 50001);

    // Clear weather sleep window: tod in [12542..23459], including negative daytime wrap.
    w.weather_state.phase = weather::Phase.Clear;
    w.daytime = -6000; // tod = 18000 (midnight)
    assert(world::can_sleep(w));
    w.daytime = -11458; // tod = 12542 (exact clear start)
    assert(world::can_sleep(w));
    w.daytime = -541; // tod = 23459 (exact clear end)
    assert(world::can_sleep(w));
    w.daytime = -11459; // tod = 12541 (1 tick before clear start)
    assert(!world::can_sleep(w));
    w.daytime = -18000; // tod = 6000 (noon)
    assert(!world::can_sleep(w));
    w.daytime = -30000; // multi-day negative wrap -> tod = 18000
    assert(world::can_sleep(w));

    // Rain sleep window: tod in [12010..23991].
    w.weather_state.phase = weather::Phase.Rain;
    w.daytime = -11990; // tod = 12010 (exact rain start)
    assert(world::can_sleep(w));
    w.daytime = -9; // tod = 23991 (exact rain end)
    assert(world::can_sleep(w));
    w.daytime = -11991; // tod = 12009 (1 tick before rain start)
    assert(!world::can_sleep(w));

    // Thunderstorm is always sleepable even with negative daytime at noon.
    w.weather_state.phase = weather::Phase.Thunder;
    w.daytime = -18000;
    assert(world::can_sleep(w));
}

fn test_aquifer_select_block_subzero_regression() {
    // Below y = 0: solid density and aquifer barriers yield DEEPSLATE; dry pockets yield CAVE_AIR.
    assert(worldgen::aquifer_select_block(-1, 0.2, 63, 0.0, 63, false) == blocks::DEEPSLATE);
    assert(worldgen::aquifer_select_block(-20, -0.5, 63, 0.9, -30, false) == blocks::DEEPSLATE);
    assert(worldgen::aquifer_select_block(-10, -0.5, 63, 0.0, -20, false) == blocks::CAVE_AIR);

    // At/above y = 0: solid density and barriers yield STONE; above sea level yields AIR.
    assert(worldgen::aquifer_select_block(0, 0.2, 63, 0.0, 63, false) == blocks::STONE);
    assert(worldgen::aquifer_select_block(20, -0.5, 63, 0.9, 10, false) == blocks::STONE);
    assert(worldgen::aquifer_select_block(70, -0.5, 63, 0.0, 63, false) == blocks::AIR);

    // Fluid bands below y = 0 remain LAVA at/below lava level and WATER/LAVA below fluid_level.
    assert(worldgen::aquifer_select_block(-54, -0.5, 63, 0.0, -20, false) == blocks::LAVA);
    assert(worldgen::aquifer_select_block(-30, -0.5, 63, 0.0, -20, false) == blocks::WATER);
    assert(worldgen::aquifer_select_block(-30, -0.5, 63, 0.0, -20, true) == blocks::LAVA);
}

fn test_y319_grass_spread_and_world_scheduler_isolation() {
    // 1. Y = 319 (chunk::MAX_Y) grass spread under daytime sky light and night-time gating.
    var w1 = world::World {};
    init_superflat_world(w1, 50002);
    w1.weather_state.phase = weather::Phase.Clear;
    world::set_daytime(w1, 6000);
    let cidx = world::find_chunk(w1, 0, 0);
    assert(cidx >= 0);

    assert(randomticks::max_local_raw_brightness(w1, 4, chunk::MAX_Y + 1, 4) == 15);
    for dx in -1..2 {
        for dz in -1..2 {
            let ox = dx as i32;
            let oz = dz as i32;
            world::set_block(w1, 4 + ox, chunk::MAX_Y, 4 + oz, blocks::DIRT);
            world::set_block(w1, 8 + ox, chunk::MAX_Y, 8 + oz, blocks::DIRT);
        }
    }
    world::set_block(w1, 4, chunk::MAX_Y, 4, blocks::GRASS_BLOCK);
    world::set_block(w1, 8, chunk::MAX_Y, 8, blocks::GRASS_BLOCK);

    var spread_world: i32 = 0;
    var spread_fast:  i32 = 0;
    for _ in 24 {
        spread_world += randomticks::tick_spreading_snowy_dirt_world_dim(
            w1,
            world::DIM_OVERWORLD,
            4,
            chunk::MAX_Y,
            4,
            blocks::GRASS_BLOCK,
        );
        spread_fast += randomticks::tick_spreading_snowy_dirt_world_in_chunk_dim(
            w1,
            world::DIM_OVERWORLD,
            cidx,
            0,
            0,
            8,
            chunk::MAX_Y,
            8,
            blocks::GRASS_BLOCK,
        );
    }
    assert(world::get_block(w1, 4, chunk::MAX_Y, 4) == blocks::GRASS_BLOCK);
    assert(world::get_block(w1, 8, chunk::MAX_Y, 8) == blocks::GRASS_BLOCK);
    assert(spread_world > 0);
    assert(spread_fast > 0);

    // At midnight (sky_darkness = 11 -> brightness 4 < 9), Y=319 grass survives without spreading.
    world::set_daytime(w1, 18000);
    assert(randomticks::max_local_raw_brightness(w1, 12, chunk::MAX_Y + 1, 12) == 4);
    for dx in -1..2 {
        for dz in -1..2 {
            world::set_block(w1, 12 + (dx as i32), chunk::MAX_Y, 12 + (dz as i32), blocks::DIRT);
        }
    }
    world::set_block(w1, 12, chunk::MAX_Y, 12, blocks::GRASS_BLOCK);
    let night_res = randomticks::tick_spreading_snowy_dirt_world_dim(
        w1,
        world::DIM_OVERWORLD,
        12,
        chunk::MAX_Y,
        12,
        blocks::GRASS_BLOCK,
    );
    assert(night_res == 0);
    assert(world::get_block(w1, 12, chunk::MAX_Y, 12) == blocks::GRASS_BLOCK);

    // 2. World scheduler isolation: due fire/fluid ticks on w1 must not leak into w2.
    var w2 = world::World {};
    init_superflat_world(w2, 50003);
    world::schedule_tick(w1, world::DIM_OVERWORLD, 1, 64, 1, 1, world::TICK_KIND_FIRE, world::TICK_PRIORITY_NORMAL);
    world::schedule_tick(w1, world::DIM_OVERWORLD, 2, 64, 2, 1, world::TICK_KIND_FLUID, world::TICK_PRIORITY_NORMAL);
    assert(world::scheduled_tick_count(w2) == 0);
    assert(!world::has_scheduled_tick(w2, world::DIM_OVERWORLD, 1, 64, 1, world::TICK_KIND_FIRE));

    world::tick(w1);

    var fire_w2: world::ScheduledTick[>..] = [];
    world::drain_due_fire(w2, fire_w2);
    assert(fire_w2.len == 0);

    var fluid_w2: world::ScheduledTick[>..] = [];
    world::drain_due_fluids(w2, fluid_w2);
    assert(fluid_w2.len == 0);

    var fire_w1: world::ScheduledTick[>..] = [];
    world::drain_due_fire(w1, fire_w1);
    assert(fire_w1.len == 1 && fire_w1[0].x == 1 && fire_w1[0].y == 64 && fire_w1[0].z == 1);

    var fluid_w1: world::ScheduledTick[>..] = [];
    world::drain_due_fluids(w1, fluid_w1);
    assert(fluid_w1.len == 1 && fluid_w1[0].x == 2 && fluid_w1[0].y == 64 && fluid_w1[0].z == 2);
}

fn run_all() {
    test_falling_blocks_parity();
    test_anvil_fall_damage_and_degrade_parity();
    test_fluid_flow_and_washing();
    test_fire_and_random_ticks();
    test_wilderness_bound_26_3_blocks_and_support();
    test_fire_target_humidity_border_parity();
    test_can_sleep_negative_daytime_regression();
    test_aquifer_select_block_subzero_regression();
    test_y319_grass_spread_and_world_scheduler_isolation();
    print("[PASS] test_area04_block_physics");
}

fn main() {
    run_all();
}
