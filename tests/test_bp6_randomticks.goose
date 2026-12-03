// BP6 Deterministic Unit Tests:
// random_tick_speed (0/3/64 + LCG), leaf decay & distance recomputation,
// grass/mycelium spread & death, ice/snow melting, copper oxidation & waxed immunity,
// vines/weeping/twisting/cave vines, budding amethyst, and sculk random-tick no-op.
import std;
import lw from "../src";
import lw.core.config;
import lw.core.java_rng;
import lw.gameplay.blocks;
import lw.world.chunk;
import lw.world.fire;
import lw.world.world;
import lw.world.randomticks;

fn init_flat(w: world::World&, seed: i64) {
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, seed);
    let _ = world::ensure_chunk(w, 0, 0);
    let _ = world::ensure_chunk(w, 1, 0);
}

fn test_lcg_and_random_tick_speed() {
    // Verify exact vanilla LCG: randValue = randValue * 3 + 1013904223 (mod 2^32)
    var st: u32 = 0;
    let x1, y1, z1 = randomticks::next_section_lcg_pos(st);
    assert(st == 1013904223);
    let k1 = st >> 2;
    assert(x1 == ((k1 & 15) as i32));
    assert(z1 == (((k1 >> 8) & 15) as i32));
    assert(y1 == (((k1 >> 16) & 15) as i32));

    let x2, y2, z2 = randomticks::next_section_lcg_pos(st);
    let expected2: u32 = ((1013904223 as u64) * 3 + 1013904223) as u32;
    assert(st == expected2);
    let k2 = st >> 2;
    assert(x2 == ((k2 & 15) as i32));
    assert(z2 == (((k2 >> 8) & 15) as i32));
    assert(y2 == (((k2 >> 16) & 15) as i32));

    // speed == 0 must do ZERO random ticks (never fall back to 3)
    var w = world::World {};
    init_flat(w, 1001);
    var r = rng { 77 };
    let decay_leaf = blocks::id_by_state_str("minecraft:oak_leaves[distance=7,persistent=false,waterlogged=false]") as u16;
    for lx in 4 {
        for lz in 4 {
            world::set_block(w, 2 + (lx as i32), -58, 2 + (lz as i32), decay_leaf);
        }
    }
    var drops: randomticks::LeafDrop[>..] = [];
    for _ in 100 {
        randomticks::tick_world_collect_drops(w, r, 0, drops);
    }
    for lx in 4 {
        for lz in 4 {
            assert(world::get_block(w, 2 + (lx as i32), -58, 2 + (lz as i32)) == decay_leaf);
        }
    }
    assert(drops.len == 0);

    // speed == 64 decays leaves rapidly over ticks
    for _ in 80 {
        randomticks::tick_world_collect_drops(w, r, 64, drops);
    }
    var remaining: i32 = 0;
    for lx in 4 {
        for lz in 4 {
            if world::get_block(w, 2 + (lx as i32), -58, 2 + (lz as i32)) == decay_leaf {
                remaining++;
            }
        }
    }
    assert(remaining < 16);
}

fn test_leaf_decay_and_distance_recompute() {
    var w = world::World {};
    init_flat(w, 1002);
    var r = rng { 88 };
    let leaf_d1 = blocks::id_by_state_str("minecraft:oak_leaves[distance=1,persistent=false,waterlogged=false]") as u16;
    let leaf_d7 = blocks::id_by_state_str("minecraft:oak_leaves[distance=7,persistent=false,waterlogged=false]") as u16;
    let leaf_persist = blocks::id_by_state_str("minecraft:oak_leaves[distance=7,persistent=true,waterlogged=false]") as u16;

    // distance == 1 must NOT decay on random tick
    world::set_block(w, 4, -58, 4, leaf_d1);
    randomticks::tick_block(w, r, 4, -58, 4);
    assert(world::get_block(w, 4, -58, 4) == leaf_d1);

    // persistent == true must NOT decay
    world::set_block(w, 6, -58, 4, leaf_persist);
    randomticks::tick_block(w, r, 6, -58, 4);
    assert(world::get_block(w, 6, -58, 4) == leaf_persist);

    // distance == 7 && !persistent decays to AIR
    world::set_block(w, 8, -58, 4, leaf_d7);
    randomticks::tick_block(w, r, 8, -58, 4);
    assert(world::get_block(w, 8, -58, 4) == blocks::AIR);

    // Breaking a log recomputes adjacent leaf distance from 1 -> 7 without deleting the leaf
    world::set_block(w, 12, -58, 4, blocks::OAK_LOG);
    world::set_block(w, 13, -58, 4, leaf_d1);
    world::set_block(w, 12, -58, 4, blocks::AIR);
    randomticks::notify_log_broken(w, world::DIM_OVERWORLD, 12, -58, 4);
    assert(world::get_block(w, 13, -58, 4) == leaf_d7);
}

fn test_grass_mycelium_and_snow_ice() {
    var w = world::World {};
    init_flat(w, 1003);
    var r = rng { 99 };

    // 1-layer snow lets grass survive (as snowy=true per Vanilla SnowyDirtBlock.updateShape);
    // 2-layer snow kills grass to dirt
    let snowy_grass = blocks::id_by_state_str("minecraft:grass_block[snowy=true]") as u16;
    world::set_block(w, 4, -60, 4, blocks::GRASS_BLOCK);
    world::set_block(w, 4, -59, 4, blocks::SNOW); // layers=1
    assert(world::get_block(w, 4, -60, 4) == snowy_grass);
    randomticks::tick_block(w, r, 4, -60, 4);
    assert(world::get_block(w, 4, -60, 4) == snowy_grass);

    world::set_block(w, 6, -60, 4, blocks::GRASS_BLOCK);
    world::set_block(w, 6, -59, 4, blocks::SNOW + 1); // layers=2
    randomticks::tick_block(w, r, 6, -60, 4);
    assert(world::get_block(w, 6, -60, 4) == blocks::DIRT);

    // Vanilla Java 26.3 SpreadingSnowyDirtBlock.canBeGrass:
    // Darkness alone (light == 0 with air above) does NOT kill grass_block.
    world::set_block(w, 2, -60, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 2, -59, 8, blocks::AIR);
    let cidx_dark = world::find_chunk(w, 0, 0);
    assert(cidx_dark >= 0);
    let dark_idx = chunk::block_index(2, -59, 8);
    chunk::set_sky_light_idx(w.chunks[cidx_dark], dark_idx, 0);
    chunk::set_block_light_idx(w.chunks[cidx_dark], dark_idx, 0);
    randomticks::tick_block(w, r, 2, -60, 8);
    assert(world::get_block(w, 2, -60, 8) == blocks::GRASS_BLOCK);

    // Vanilla fluid amount == 8 (source/falling water) kills grass, while shallow flowing water (level 1..7)
    // does NOT kill existing grass, yet still blocks grass propagation (canPropagate).
    world::set_block(w, 4, -60, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 4, -59, 8, blocks::WATER + 3); // flowing level=3 (amount=5 < 8)
    randomticks::tick_block(w, r, 4, -60, 8);
    assert(world::get_block(w, 4, -60, 8) == blocks::GRASS_BLOCK);
    assert(!randomticks::can_propagate_grass_at(w, 4, -60, 8));

    world::set_block(w, 6, -60, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 6, -59, 8, blocks::WATER); // source level=0 (amount=8)
    randomticks::tick_block(w, r, 6, -60, 8);
    assert(world::get_block(w, 6, -60, 8) == blocks::DIRT);

    world::set_block(w, 8, -60, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 8, -59, 8, blocks::WATER + 8); // falling level=8 (amount=8)
    randomticks::tick_block(w, r, 8, -60, 8);
    assert(world::get_block(w, 8, -60, 8) == blocks::DIRT);

    // Non-opaque ice above grass_block does NOT kill grass.
    world::set_block(w, 12, -60, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 12, -59, 8, blocks::ICE);
    randomticks::tick_block(w, r, 12, -60, 8);
    assert(world::get_block(w, 12, -60, 8) == blocks::GRASS_BLOCK);

    // Opaque stone above grass_block kills grass to dirt.
    world::set_block(w, 14, -60, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 14, -59, 8, blocks::STONE);
    randomticks::tick_block(w, r, 14, -60, 8);
    assert(world::get_block(w, 14, -60, 8) == blocks::DIRT);

    // Snow layers 1..8 all melt when block light > 11 (adjacent glowstone = light 14)
    world::set_block(w, 10, -60, 4, blocks::GLOWSTONE);
    world::set_block(w, 11, -60, 4, blocks::SNOW + 3); // layers=4
    randomticks::tick_block(w, r, 11, -60, 4);
    assert(world::get_block(w, 11, -60, 4) == blocks::AIR);

    // Ice melts to WATER in Overworld next to glowstone, and to AIR in Nether
    world::set_block(w, 9, -60, 4, blocks::ICE);
    randomticks::tick_block(w, r, 9, -60, 4);
    assert(world::get_block(w, 9, -60, 4) == blocks::WATER);

    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 0, 0);
    world::set_block_dim(w, world::DIM_NETHER, 4, 60, 4, blocks::ICE);
    world::set_block_dim(w, world::DIM_NETHER, 5, 60, 4, blocks::GLOWSTONE);
    var drops: randomticks::LeafDrop[>..] = [];
    randomticks::tick_block_dim_collect_drops(w, world::DIM_NETHER, r, 4, 60, 4, drops);
    assert(world::get_block_dim(w, world::DIM_NETHER, 4, 60, 4) == blocks::AIR);
}

fn test_copper_oxidation_and_waxed_immunity() {
    var w = world::World {};
    init_flat(w, 1004);
    var r = rng { 1234 };

    let copper = blocks::id_by_name("minecraft:copper_block");
    let exposed = blocks::id_by_name("minecraft:exposed_copper");
    let weathered = blocks::id_by_name("minecraft:weathered_copper");
    let oxidized = blocks::id_by_name("minecraft:oxidized_copper");
    let waxed = blocks::id_by_name("minecraft:waxed_copper_block");
    assert(copper != blocks::AIR && exposed != blocks::AIR && weathered != blocks::AIR && oxidized != blocks::AIR);
    assert(waxed != blocks::AIR);

    // Waxed copper is completely immune
    world::set_block(w, 2, -60, 2, waxed);
    for _ in 500 {
        randomticks::tick_block(w, r, 2, -60, 2);
    }
    assert(world::get_block(w, 2, -60, 2) == waxed);

    // Younger-neighbor abort: exposed_copper within Manhattan <= 4 of unaffected copper_block MUST NOT oxidize
    world::set_block(w, 20, -60, 20, copper);
    world::set_block(w, 21, -60, 20, exposed);
    for _ in 500 {
        randomticks::tick_block(w, r, 21, -60, 20);
    }
    assert(world::get_block(w, 21, -60, 20) == exposed);

    // Isolated copper_block progresses through all 4 stages to oxidized_copper
    world::set_block(w, 10, -60, 10, copper);
    for _ in 4000 {
        randomticks::tick_block(w, r, 10, -60, 10);
        if world::get_block(w, 10, -60, 10) == oxidized { break; }
    }
    assert(world::get_block(w, 10, -60, 10) == oxidized);

    // Stateful copper preserves properties across oxidation
    let slab_u = blocks::id_by_state_str("minecraft:cut_copper_slab[type=top,waterlogged=true]") as u16;
    let slab_e = blocks::id_by_state_str("minecraft:exposed_cut_copper_slab[type=top,waterlogged=true]") as u16;
    let next_s, ok_s = randomticks::next_copper_state(slab_u, "minecraft:cut_copper_slab");
    assert(ok_s && next_s == slab_e);
}

fn test_vines_amethyst_and_sculk() {
    var w = world::World {};
    init_flat(w, 1005);
    var r = rng { 5678 };

    // Weeping vines grow downward and convert head to plant
    let weep0 = blocks::id_by_state_str("minecraft:weeping_vines[age=0]") as u16;
    let weep1 = blocks::id_by_state_str("minecraft:weeping_vines[age=1]") as u16;
    let weep_plant = blocks::id_by_name("minecraft:weeping_vines_plant");
    world::set_block(w, 4, -55, 4, blocks::STONE);
    world::set_block(w, 4, -56, 4, weep0);
    for _ in 100 {
        if world::get_block(w, 4, -56, 4) == weep_plant { break; }
        randomticks::tick_block(w, r, 4, -56, 4);
    }
    assert(world::get_block(w, 4, -56, 4) == weep_plant);
    assert(world::get_block(w, 4, -57, 4) == weep1);

    // Twisting vines grow upward
    let twist0 = blocks::id_by_state_str("minecraft:twisting_vines[age=0]") as u16;
    let twist1 = blocks::id_by_state_str("minecraft:twisting_vines[age=1]") as u16;
    let twist_plant = blocks::id_by_name("minecraft:twisting_vines_plant");
    world::set_block(w, 8, -60, 4, twist0);
    for _ in 100 {
        if world::get_block(w, 8, -60, 4) == twist_plant { break; }
        randomticks::tick_block(w, r, 8, -60, 4);
    }
    assert(world::get_block(w, 8, -60, 4) == twist_plant);
    assert(world::get_block(w, 8, -59, 4) == twist1);

    // Budding amethyst grows small -> medium -> large -> cluster
    let budding = blocks::id_by_name("minecraft:budding_amethyst");
    let cluster_up = blocks::id_by_state_str("minecraft:amethyst_cluster[facing=up,waterlogged=false]") as u16;
    world::set_block(w, 12, -58, 4, budding);
    for _ in 400 {
        randomticks::tick_block(w, r, 12, -58, 4);
        if world::get_block(w, 12, -57, 4) == cluster_up { break; }
    }
    assert(world::get_block(w, 12, -57, 4) == cluster_up);

    // Sculk blocks are strict no-ops on random ticks
    let sculk = blocks::id_by_name("minecraft:sculk");
    let sculk_vein = blocks::id_by_state_str("minecraft:sculk_vein[down=true,east=false,north=false,south=false,up=false,waterlogged=false,west=false]") as u16;
    world::set_block(w, 16, -60, 4, sculk);
    world::set_block(w, 16, -59, 4, sculk_vein);
    for _ in 100 {
        randomticks::tick_block(w, r, 16, -60, 4);
        randomticks::tick_block(w, r, 16, -59, 4);
    }
    assert(world::get_block(w, 16, -60, 4) == sculk);
    assert(world::get_block(w, 16, -59, 4) == sculk_vein);
}

fn test_grass_spread_rng_and_light_parity() {
    var w = world::World {};
    init_flat(w, 1006);

    let cidx = world::find_chunk(w, 0, 0);
    assert(cidx >= 0);

    // 1. Night-time sky darkening: at midnight (daytime=18000, sky_darkness=11),
    // open sky (sky=15, block=0) yields max_local_raw_brightness == 4 (< 9), so grass
    // survives but MUST NOT spread and MUST consume 0 RNG draws.
    world::set_daytime(w, 18000);
    assert(world::sky_darkness(w) == 11);
    world::set_block(w, 8, -56, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 8, -55, 8, blocks::AIR);
    world::set_block(w, 9, -56, 8, blocks::DIRT);
    world::set_block(w, 9, -55, 8, blocks::AIR);
    chunk::set_sky_light_idx(w.chunks[cidx], chunk::block_index(8, -55, 8), 15);
    chunk::set_block_light_idx(w.chunks[cidx], chunk::block_index(8, -55, 8), 0);
    assert(randomticks::max_local_raw_brightness(w, 8, -55, 8) == 4);

    var jr_night = fire::java_rng_from_seed(424242);
    let night_state_before = jr_night.state;
    let res_night = randomticks::tick_spreading_snowy_dirt_java_rng_dim(
        w, world::DIM_OVERWORLD, jr_night, 8, -56, 8, blocks::GRASS_BLOCK,
    );
    assert(res_night == 0);
    assert(jr_night.state == night_state_before); // 0 RNG draws when light < 9
    assert(world::get_block(w, 8, -56, 8) == blocks::GRASS_BLOCK);
    assert(world::get_block(w, 9, -56, 8) == blocks::DIRT);

    // At midnight with block_light == 9 above grass, max_local_raw_brightness == 9 -> spread enabled.
    chunk::set_block_light_idx(w.chunks[cidx], chunk::block_index(8, -55, 8), 9);
    assert(randomticks::max_local_raw_brightness(w, 8, -55, 8) == 9);

    // 2. Decay path MUST consume 0 RNG draws and return -1.
    world::set_block(w, 4, -56, 4, blocks::GRASS_BLOCK);
    world::set_block(w, 4, -55, 4, blocks::STONE);
    var jr_decay = fire::java_rng_from_seed(13579);
    let decay_state_before = jr_decay.state;
    let res_decay = randomticks::tick_spreading_snowy_dirt_java_rng_dim(
        w, world::DIM_OVERWORLD, jr_decay, 4, -56, 4, blocks::GRASS_BLOCK,
    );
    assert(res_decay == -1);
    assert(jr_decay.state == decay_state_before);
    assert(world::get_block(w, 4, -56, 4) == blocks::DIRT);

    // 3. Bit-exact Vanilla 48-bit JavaRng 4-attempt spread loop & exact 12-draw consumption:
    // Fill a 3x5x3 dirt box around (8, -56, 8) with air above each candidate (skipping center).
    world::set_daytime(w, 6000); // midday clear -> sky_darkness == 0
    assert(world::sky_darkness(w) == 0);
    var dy: i32 = -3;
    while dy <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            var dx: i32 = -1;
            while dx <= 1 {
                if !(dx == 0 && dy == 0 && dz == 0) {
                    world::set_block(w, 8 + dx, -56 + dy, 8 + dz, blocks::DIRT);
                }
                dx++;
            }
            dz++;
        }
        dy++;
    }
    // Clear air above the top layer of the box so top targets can propagate.
    var cdz: i32 = -1;
    while cdz <= 1 {
        var cdx: i32 = -1;
        while cdx <= 1 {
            world::set_block(w, 8 + cdx, -54, 8 + cdz, blocks::AIR);
            cdx++;
        }
        cdz++;
    }
    world::set_block(w, 8, -56, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 8, -55, 8, blocks::AIR);
    chunk::set_sky_light_idx(w.chunks[cidx], chunk::block_index(8, -55, 8), 15);

    var jr_actual = fire::java_rng_from_seed(987654321);
    var jr_ref = fire::java_rng_from_seed(987654321);
    let _ = randomticks::tick_spreading_snowy_dirt_java_rng_dim(
        w, world::DIM_OVERWORLD, jr_actual, 8, -56, 8, blocks::GRASS_BLOCK,
    );
    // Advance reference RNG by exact Vanilla 4 x (nextInt(3), nextInt(5), nextInt(3)) draws.
    for _ in 4 {
        let _ = fire::java_rng_next_int(jr_ref, 3);
        let _ = fire::java_rng_next_int(jr_ref, 5);
        let _ = fire::java_rng_next_int(jr_ref, 3);
    }
    assert(jr_actual.state == jr_ref.state);

    // 4. Lava rules: lava source (amount=8) kills grass; shallow flowing lava (level=3, amount=5)
    // does NOT kill grass and is not FluidTags.WATER so can_propagate_grass_at remains true.
    world::set_block(w, 12, -56, 4, blocks::GRASS_BLOCK);
    world::set_block(w, 12, -55, 4, blocks::LAVA);
    assert(!randomticks::can_be_grass_at(w, 12, -56, 4));
    world::set_block(w, 14, -56, 4, blocks::GRASS_BLOCK);
    world::set_block(w, 14, -55, 4, blocks::LAVA + 3);
    assert(randomticks::can_be_grass_at(w, 14, -56, 4));
    assert(randomticks::can_propagate_grass_at(w, 14, -56, 4));

    // 5. Build ceiling (y == MAX_Y): void air above allows both survival and propagation.
    world::set_block(w, 2, chunk::MAX_Y, 2, blocks::DIRT);
    assert(randomticks::can_be_grass_at(w, 2, chunk::MAX_Y, 2));
    assert(randomticks::can_propagate_grass_at(w, 2, chunk::MAX_Y, 2));

    // 6. Non-Overworld (DIM_NETHER): no sky light, decays under stone, spreads only with block_light >= 9.
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 0, 0);
    world::set_block_dim(w, world::DIM_NETHER, 6, 60, 6, blocks::GRASS_BLOCK);
    world::set_block_dim(w, world::DIM_NETHER, 6, 61, 6, blocks::STONE);
    var r_nether = rng { 314 };
    var drops_nether: randomticks::LeafDrop[>..] = [];
    randomticks::tick_block_dim_collect_drops(w, world::DIM_NETHER, r_nether, 6, 60, 6, drops_nether);
    assert(world::get_block_dim(w, world::DIM_NETHER, 6, 60, 6) == blocks::DIRT);
}

fn test_world_java_rng_and_live_light_wiring() {
    var w = world::World {};
    init_flat(w, 1007);

    // 1. world::init deterministically seeds w.java_rng from w.seed.
    let expected_init = java_rng::from_seed(1007);
    assert(w.java_rng.state == expected_init.state);

    // 2. Live randomticks::tick_block on grass_block consumes w.java_rng (12 draws) and leaves r: rng untouched.
    world::set_daytime(w, 6000);
    var dy: i32 = -3;
    while dy <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            var dx: i32 = -1;
            while dx <= 1 {
                if !(dx == 0 && dy == 0 && dz == 0) {
                    world::set_block(w, 8 + dx, -56 + dy, 8 + dz, blocks::DIRT);
                }
                dx++;
            }
            dz++;
        }
        dy++;
    }
    var cdz: i32 = -1;
    while cdz <= 1 {
        var cdx: i32 = -1;
        while cdx <= 1 {
            world::set_block(w, 8 + cdx, -54, 8 + cdz, blocks::AIR);
            cdx++;
        }
        cdz++;
    }
    world::set_block(w, 8, -56, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 8, -55, 8, blocks::AIR);
    let _ = world::process_dirty_light(w, 8);
    assert(randomticks::max_local_raw_brightness(w, 8, -55, 8) >= 9);

    world::set_java_rng_seed(w, 777777);
    var jr_ref = java_rng::from_seed(777777);
    var r_live = rng { 555 };
    var r_ref = rng { 555 };
    randomticks::tick_block(w, r_live, 8, -56, 8);
    for _ in 4 {
        let _ = java_rng::next_int(jr_ref, 3);
        let _ = java_rng::next_int(jr_ref, 5);
        let _ = java_rng::next_int(jr_ref, 3);
    }
    assert(w.java_rng.state == jr_ref.state);
    assert(r_live.rand_int(65536) == r_ref.rand_int(65536));

    // 3. Two worlds with the same seed produce bit-identical grass spread and w.java_rng state.
    var wa = world::World {};
    var wb = world::World {};
    init_flat(wa, 26305);
    init_flat(wb, 26305);
    world::set_daytime(wa, 6000);
    world::set_daytime(wb, 6000);
    var sz: i32 = -1;
    while sz <= 1 {
        var sx: i32 = -1;
        while sx <= 1 {
            let blk = if sx == 0 && sz == 0 { blocks::GRASS_BLOCK } else { blocks::DIRT };
            world::set_block(wa, 8 + sx, -60, 8 + sz, blk);
            world::set_block(wb, 8 + sx, -60, 8 + sz, blk);
            world::set_block(wa, 8 + sx, -59, 8 + sz, blocks::AIR);
            world::set_block(wb, 8 + sx, -59, 8 + sz, blocks::AIR);
            sx++;
        }
        sz++;
    }
    let _ = world::process_dirty_light(wa, 8);
    let _ = world::process_dirty_light(wb, 8);
    var ra = rng { 11 };
    var rb = rng { 99 };
    for _ in 6 {
        randomticks::tick_block(wa, ra, 8, -60, 8);
        randomticks::tick_block(wb, rb, 8, -60, 8);
    }
    assert(wa.java_rng.state == wb.java_rng.state);
    var vz: i32 = -1;
    while vz <= 1 {
        var vx: i32 = -1;
        while vx <= 1 {
            assert(world::get_block(wa, 8 + vx, -60, 8 + vz) == world::get_block(wb, 8 + vx, -60, 8 + vz));
            vx++;
        }
        vz++;
    }

    // 4. Live process_dirty_light gating: enclosed dark chamber blocks spread (0 draws);
    //    placing a torch and running process_dirty_light enables spread (12 draws).
    var ez: i32 = 5;
    while ez <= 11 {
        var ex: i32 = 19;
        while ex <= 25 {
            var ey: i32 = -57;
            while ey <= -53 {
                let is_shell = ex == 19 || ex == 25 || ez == 5 || ez == 11 || ey == -57 || ey == -53;
                world::set_block(w, ex, ey, ez, if is_shell { blocks::STONE } else { blocks::AIR });
                ey++;
            }
            ex++;
        }
        ez++;
    }
    world::set_block(w, 22, -56, 8, blocks::GRASS_BLOCK);
    world::set_block(w, 23, -56, 8, blocks::DIRT);
    while w.pending_light_edits.len > 0 || w.dirty_light.len > 0 {
        let _ = world::process_dirty_light(w, 16);
    }
    let _ = world::relight_chunk_3x3(w, world::DIM_OVERWORLD, 1, 0);
    assert(randomticks::max_local_raw_brightness(w, 22, -55, 8) < 9);
    let st_dark = w.java_rng.state;
    randomticks::tick_block(w, r_live, 22, -56, 8);
    assert(w.java_rng.state == st_dark);
    assert(world::get_block(w, 23, -56, 8) == blocks::DIRT);

    world::set_block(w, 22, -55, 7, blocks::TORCH);
    let _ = world::process_dirty_light(w, 8);
    assert(randomticks::max_local_raw_brightness(w, 22, -55, 8) >= 9);
    randomticks::tick_block(w, r_live, 22, -56, 8);
    assert(w.java_rng.state != st_dark);

    // 5. DIM_NETHER mycelium spread gated by live block_light via w.java_rng.
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 0, 0);
    var nz: i32 = 7;
    while nz <= 9 {
        var nx: i32 = 7;
        while nx <= 9 {
            let nb = if nx == 8 && nz == 8 { blocks::MYCELIUM } else { blocks::DIRT };
            world::set_block_dim(w, world::DIM_NETHER, nx, 60, nz, nb);
            world::set_block_dim(w, world::DIM_NETHER, nx, 61, nz, blocks::AIR);
            nx++;
        }
        nz++;
    }
    let _ = world::process_dirty_light(w, 8);
    assert(randomticks::max_local_raw_brightness_dim(w, world::DIM_NETHER, 8, 61, 8) == 0);
    let st_nether_dark = w.java_rng.state;
    var ndrops: randomticks::LeafDrop[>..] = [];
    randomticks::tick_block_dim_collect_drops(w, world::DIM_NETHER, r_live, 8, 60, 8, ndrops);
    assert(w.java_rng.state == st_nether_dark);

    world::set_block_dim(w, world::DIM_NETHER, 8, 62, 8, blocks::GLOWSTONE);
    let _ = world::process_dirty_light(w, 8);
    assert(randomticks::max_local_raw_brightness_dim(w, world::DIM_NETHER, 8, 61, 8) >= 9);
    for _ in 20 {
        randomticks::tick_block_dim_collect_drops(w, world::DIM_NETHER, r_live, 8, 60, 8, ndrops);
    }
    var mycel_spread: i32 = 0;
    var mz:           i32 = 7;
    while mz <= 9 {
        var mx: i32 = 7;
        while mx <= 9 {
            if !(mx == 8 && mz == 8) && world::get_block_dim(w, world::DIM_NETHER, mx, 60, mz) == blocks::MYCELIUM {
                mycel_spread++;
            }
            mx++;
        }
        mz++;
    }
    assert(mycel_spread > 0);

    // 6. Placing normal fire advances w.java_rng by 1 next_int(10) draw for Vanilla 30 + nextInt(10) delay.
    let fire_id = blocks::id_by_name("minecraft:fire");
    assert(fire_id != blocks::AIR);
    world::set_java_rng_seed(w, 4242);
    var fire_ref = java_rng::from_seed(4242);
    let _ = java_rng::next_int(fire_ref, 10);
    world::set_block(w, 2, -60, 2, fire_id);
    assert(w.java_rng.state == fire_ref.state);
}

fn run_all() {
    test_lcg_and_random_tick_speed();
    test_leaf_decay_and_distance_recompute();
    test_grass_mycelium_and_snow_ice();
    test_grass_spread_rng_and_light_parity();
    test_world_java_rng_and_live_light_wiring();
    test_copper_oxidation_and_waxed_immunity();
    test_vines_amethyst_and_sculk();
    print("[PASS] test_bp6_randomticks");
}

fn main() {
    run_all();
}
