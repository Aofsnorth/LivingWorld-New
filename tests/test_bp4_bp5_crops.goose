// Deterministic Java 26.3 parity tests for BP4+BP5 (Random Ticks: Crops, Plants, Farmland, Saplings & Copper).
namespace test_bp4_bp5_crops;

import std;
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.world;
import lw.world.randomticks;

fn approx_eq(a: f32, b: f32) -> bool {
    let diff = a - b;
    let ad = if diff < 0.0 { -diff } else { diff };
    return ad < 0.001;
}

fn init_flat_world(w: world::World&, seed: i64) {
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, seed);
    for cz in 3 {
        for cx in 3 {
            let _ = world::ensure_chunk(w, cx as i32, cz as i32);
        }
    }
    let _ = world::process_dirty_light(w, 64);
}

fn test_crop_growth_speed_formula() {
    var w = world::World {};
    init_flat_world(w, 1001);

    // Clear 3x3 base at y=3 to dirt first
    var dx: i32 = -2;
    while dx <= 2 {
        var dz: i32 = -2;
        while dz <= 2 {
            world::set_block(w, 10 + dx, 3, 10 + dz, blocks::DIRT);
            world::set_block(w, 10 + dx, 4, 10 + dz, blocks::AIR);
            dz++;
        }
        dx++;
    }

    // 1. Single dry farmland (moisture=0) surrounded by dirt: f = 1.0 + 1.0 = 2.0, bound = floor(25/2) + 1 = 13
    world::set_block(w, 10, 3, 10, blocks::FARMLAND);
    world::set_block(w, 10, 4, 10, blocks::WHEAT);
    let s_dry_1 = randomticks::crop_growth_speed(w, 10, 4, 10, "minecraft:wheat");
    assert(approx_eq(s_dry_1, 2.0));
    assert(randomticks::crop_growth_bound(s_dry_1) == 13);

    // 2. Single hydrated farmland (moisture=7) surrounded by dirt: f = 1.0 + 3.0 = 4.0, bound = floor(25/4) + 1 = 7
    world::set_block(w, 10, 3, 10, blocks::FARMLAND + 7);
    let s_wet_1 = randomticks::crop_growth_speed(w, 10, 4, 10, "minecraft:wheat");
    assert(approx_eq(s_wet_1, 4.0));
    assert(randomticks::crop_growth_bound(s_wet_1) == 7);

    // 3. Full 3x3 dry farmland: f = 1.0 + 1.0 + 8*(1.0/4.0) = 4.0
    dx = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            world::set_block(w, 10 + dx, 3, 10 + dz, blocks::FARMLAND);
            dz++;
        }
        dx++;
    }
    let s_dry_3x3 = randomticks::crop_growth_speed(w, 10, 4, 10, "minecraft:wheat");
    assert(approx_eq(s_dry_3x3, 4.0));

    // 4. Full 3x3 hydrated farmland: f = 1.0 + 3.0 + 8*(3.0/4.0) = 10.0, bound = floor(25/10) + 1 = 3
    dx = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            world::set_block(w, 10 + dx, 3, 10 + dz, blocks::FARMLAND + 7);
            dz++;
        }
        dx++;
    }
    let s_wet_3x3 = randomticks::crop_growth_speed(w, 10, 4, 10, "minecraft:wheat");
    assert(approx_eq(s_wet_3x3, 10.0));
    assert(randomticks::crop_growth_bound(s_wet_3x3) == 3);

    // 5. Same-crop E/W row ONLY -> NO penalty (f stays 10.0)
    world::set_block(w, 9, 4, 10, blocks::WHEAT);
    world::set_block(w, 11, 4, 10, blocks::WHEAT);
    let s_row = randomticks::crop_growth_speed(w, 10, 4, 10, "minecraft:wheat");
    assert(approx_eq(s_row, 10.0));

    // 6. Same-crop E/W AND N/S -> halved to 5.0 (bound = 6)
    world::set_block(w, 10, 4, 9, blocks::WHEAT);
    let s_cross = randomticks::crop_growth_speed(w, 10, 4, 10, "minecraft:wheat");
    assert(approx_eq(s_cross, 5.0));
    assert(randomticks::crop_growth_bound(s_cross) == 6);

    // 7. Diagonal same-crop ONLY -> halved to 5.0
    world::set_block(w, 9, 4, 10, blocks::AIR);
    world::set_block(w, 11, 4, 10, blocks::AIR);
    world::set_block(w, 10, 4, 9, blocks::AIR);
    world::set_block(w, 9, 4, 9, blocks::WHEAT);
    let s_diag = randomticks::crop_growth_speed(w, 10, 4, 10, "minecraft:wheat");
    assert(approx_eq(s_diag, 5.0));

    // 8. Different crop on diagonal (carrots next to wheat) -> NO penalty (f stays 10.0)
    let carrots = blocks::id_by_name("minecraft:carrots");
    world::set_block(w, 9, 4, 9, carrots);
    let s_alt = randomticks::crop_growth_speed(w, 10, 4, 10, "minecraft:wheat");
    assert(approx_eq(s_alt, 10.0));
}

fn test_light_gate_and_crop_variants() {
    var w = world::World {};
    init_flat_world(w, 1002);
    var r = rng { 5555 };

    // Build a dark enclosed box around (6, 4, 6) so light < 9
    var dx: i32 = -2;
    while dx <= 2 {
        var dz: i32 = -2;
        while dz <= 2 {
            var dy: i32 = 0;
            while dy <= 4 {
                if dx == -2 || dx == 2 || dz == -2 || dz == 2 || dy == 0 || dy == 4 {
                    world::set_block(w, 6 + dx, 3 + dy, 6 + dz, blocks::STONE);
                }
                dy++;
            }
            dz++;
        }
        dx++;
    }
    world::set_block(w, 6, 3, 6, blocks::FARMLAND + 7);
    world::set_block(w, 6, 4, 6, blocks::WHEAT);
    let _ = world::relight_chunk_3x3(w, world::DIM_OVERWORLD, 0, 0);
    assert(randomticks::effective_light(w, 6, 4, 6) < 9);
    for _ in 60 {
        let _ = randomticks::tick_growth_block(w, r, 6, 4, 6);
    }
    // Must NOT grow in darkness
    assert(world::get_block(w, 6, 4, 6) == blocks::WHEAT);

    // Open sky crops: wheat, carrots, potatoes, beetroots all advance to max age
    let carrots0 = blocks::id_by_name("minecraft:carrots");
    let potatoes0 = blocks::id_by_name("minecraft:potatoes");
    let beetroots0 = blocks::id_by_name("minecraft:beetroots");
    let wheat7 = blocks::id_by_state_str("minecraft:wheat[age=7]") as u16;
    let carrots7 = blocks::id_by_state_str("minecraft:carrots[age=7]") as u16;
    let potatoes7 = blocks::id_by_state_str("minecraft:potatoes[age=7]") as u16;
    let beetroots3 = blocks::id_by_state_str("minecraft:beetroots[age=3]") as u16;

    world::set_block(w, 20, 3, 6, blocks::FARMLAND + 7);
    world::set_block(w, 20, 4, 6, blocks::WHEAT);
    world::set_block(w, 22, 3, 6, blocks::FARMLAND + 7);
    world::set_block(w, 22, 4, 6, carrots0);
    world::set_block(w, 24, 3, 6, blocks::FARMLAND + 7);
    world::set_block(w, 24, 4, 6, potatoes0);
    world::set_block(w, 26, 3, 6, blocks::FARMLAND + 7);
    world::set_block(w, 26, 4, 6, beetroots0);

    for _ in 200 {
        let _ = randomticks::tick_growth_block(w, r, 20, 4, 6);
        let _ = randomticks::tick_growth_block(w, r, 22, 4, 6);
        let _ = randomticks::tick_growth_block(w, r, 24, 4, 6);
        let _ = randomticks::tick_growth_block(w, r, 26, 4, 6);
    }
    assert(world::get_block(w, 20, 4, 6) == wheat7);
    assert(world::get_block(w, 22, 4, 6) == carrots7);
    assert(world::get_block(w, 24, 4, 6) == potatoes7);
    assert(world::get_block(w, 26, 4, 6) == beetroots3);
}

fn test_melon_and_pumpkin_stems() {
    var w = world::World {};
    init_flat_world(w, 1003);
    var r = rng { 7777 };

    let melon_stem0 = blocks::id_by_state_str("minecraft:melon_stem[age=0]") as u16;
    let pumpkin_stem0 = blocks::id_by_state_str("minecraft:pumpkin_stem[age=0]") as u16;
    let melon_blk = blocks::id_by_name("minecraft:melon");
    let pumpkin_blk = blocks::id_by_name("minecraft:pumpkin");

    world::set_block(w, 10, 3, 20, blocks::FARMLAND + 7);
    world::set_block(w, 10, 4, 20, melon_stem0);
    world::set_block(w, 11, 3, 20, blocks::DIRT);
    world::set_block(w, 9, 3, 20, blocks::DIRT);
    world::set_block(w, 10, 3, 19, blocks::DIRT);
    world::set_block(w, 10, 3, 21, blocks::DIRT);

    world::set_block(w, 16, 3, 20, blocks::FARMLAND + 7);
    world::set_block(w, 16, 4, 20, pumpkin_stem0);
    world::set_block(w, 17, 3, 20, blocks::DIRT);
    world::set_block(w, 15, 3, 20, blocks::DIRT);
    world::set_block(w, 16, 3, 19, blocks::DIRT);
    world::set_block(w, 16, 3, 21, blocks::DIRT);

    for _ in 250 {
        let _ = randomticks::tick_growth_block(w, r, 10, 4, 20);
        let _ = randomticks::tick_growth_block(w, r, 16, 4, 20);
    }

    var mstem_name: u8[>..] = [];
    blocks::append_name(world::get_block(w, 10, 4, 20), mstem_name);
    assert(mstem_name == "minecraft:attached_melon_stem");
    let has_melon = world::get_block(w, 11, 4, 20) == melon_blk ||
                    world::get_block(w, 9, 4, 20) == melon_blk ||
                    world::get_block(w, 10, 4, 19) == melon_blk ||
                    world::get_block(w, 10, 4, 21) == melon_blk;
    assert(has_melon);

    var pstem_name: u8[>..] = [];
    blocks::append_name(world::get_block(w, 16, 4, 20), pstem_name);
    assert(pstem_name == "minecraft:attached_pumpkin_stem");
    let has_pumpkin = world::get_block(w, 17, 4, 20) == pumpkin_blk ||
                      world::get_block(w, 15, 4, 20) == pumpkin_blk ||
                      world::get_block(w, 16, 4, 19) == pumpkin_blk ||
                      world::get_block(w, 16, 4, 21) == pumpkin_blk;
    assert(has_pumpkin);
}

fn test_farmland_hydration_drying_and_trampling() {
    var w = world::World {};
    init_flat_world(w, 1004);
    var r = rng { 2026 };

    // Water at (4, 3, 4): (8, 3, 4) is distance 4 -> hydrates; (9, 3, 4) is distance 5 -> dries to dirt
    world::set_block(w, 4, 3, 4, blocks::WATER);
    world::set_block(w, 8, 3, 4, blocks::FARMLAND);
    world::set_block(w, 9, 3, 4, blocks::FARMLAND);
    assert(randomticks::tick_growth_block(w, r, 8, 3, 4));
    assert(world::get_block(w, 8, 3, 4) == blocks::FARMLAND + 7);
    assert(randomticks::tick_growth_block(w, r, 9, 3, 4));
    assert(world::get_block(w, 9, 3, 4) == blocks::DIRT);

    // Dry farmland with a stem above stays farmland (does not revert to dirt)
    let melon_stem0 = blocks::id_by_state_str("minecraft:melon_stem[age=0]") as u16;
    world::set_block(w, 24, 3, 24, blocks::FARMLAND);
    world::set_block(w, 24, 4, 24, melon_stem0);
    assert(randomticks::tick_growth_block(w, r, 24, 3, 24));
    assert(world::get_block(w, 24, 3, 24) == blocks::FARMLAND);

    // Solid block above farmland turns it to dirt immediately on tick
    world::set_block(w, 26, 3, 24, blocks::FARMLAND + 7);
    world::set_block(w, 26, 4, 24, blocks::STONE);
    assert(randomticks::tick_growth_block(w, r, 26, 3, 24));
    assert(world::get_block(w, 26, 3, 24) == blocks::DIRT);

    // Trampling: mob_griefing=false or fall<=0.5 never tramples; fall>=1.5 with mob_griefing=true tramples
    world::set_block(w, 28, 3, 24, blocks::FARMLAND + 7);
    assert(!randomticks::trample_farmland(w, r, 28, 3, 24, 2.0, false));
    assert(!randomticks::trample_farmland(w, r, 28, 3, 24, 0.5, true));
    assert(world::get_block(w, 28, 3, 24) == blocks::FARMLAND + 7);
    assert(randomticks::trample_farmland(w, r, 28, 3, 24, 1.6, true));
    assert(world::get_block(w, 28, 3, 24) == blocks::DIRT);
}

fn test_sugar_cane_and_cactus_16_tick_age() {
    var w = world::World {};
    init_flat_world(w, 1005);
    var r = rng { 3030 };

    // Sugar cane: 15 ticks advance age 0->15 without growing y+1; 16th tick grows y+1 and resets y to age=0
    world::set_block(w, 4, 3, 30, blocks::SAND);
    world::set_block(w, 4, 4, 30, blocks::SUGAR_CANE);
    for _ in 15 {
        let _ = randomticks::tick_growth_block(w, r, 4, 4, 30);
    }
    assert(world::get_block(w, 4, 4, 30) == blocks::SUGAR_CANE + 15);
    assert(world::get_block(w, 4, 5, 30) == blocks::AIR);

    // 16th tick spawns sugar cane at y=5 and resets y=4 to age=0
    let _ = randomticks::tick_growth_block(w, r, 4, 4, 30);
    assert(world::get_block(w, 4, 4, 30) == blocks::SUGAR_CANE);
    assert(world::get_block(w, 4, 5, 30) == blocks::SUGAR_CANE);

    // Grow second segment to height 3 (16 ticks on y=5)
    for _ in 16 {
        let _ = randomticks::tick_growth_block(w, r, 4, 5, 30);
    }
    assert(world::get_block(w, 4, 6, 30) == blocks::SUGAR_CANE);

    // Max height 3: ticking y=6 must NOT grow into y=7
    for _ in 20 {
        let _ = randomticks::tick_growth_block(w, r, 4, 6, 30);
    }
    assert(world::get_block(w, 4, 7, 30) == blocks::AIR);

    // Cactus: 16-tick age + max height 3 + crowding guard
    world::set_block(w, 8, 3, 30, blocks::SAND);
    world::set_block(w, 8, 4, 30, blocks::CACTUS);
    for _ in 15 {
        let _ = randomticks::tick_growth_block(w, r, 8, 4, 30);
    }
    assert(world::get_block(w, 8, 4, 30) == blocks::CACTUS + 15);
    assert(world::get_block(w, 8, 5, 30) == blocks::AIR);
    let _ = randomticks::tick_growth_block(w, r, 8, 4, 30);
    assert(world::get_block(w, 8, 4, 30) == blocks::CACTUS);
    assert(world::get_block(w, 8, 5, 30) == blocks::CACTUS);

    // Crowded cactus at y=5 -> y=6 has adjacent stone, must NOT place cactus at y=6
    world::set_block(w, 9, 6, 30, blocks::STONE);
    for _ in 16 {
        let _ = randomticks::tick_growth_block(w, r, 8, 5, 30);
    }
    assert(world::get_block(w, 8, 6, 30) == blocks::AIR);
}

fn test_bamboo_nether_wart_cocoa_berries_sapling() {
    var w = world::World {};
    init_flat_world(w, 1006);
    var r = rng { 8080 };

    // 1. Bamboo sapling -> bamboo stalk -> multi-block growth up to <= 16
    let b_sap = blocks::id_by_name("minecraft:bamboo_sapling");
    world::set_block(w, 14, 3, 30, blocks::DIRT);
    world::set_block(w, 14, 4, 30, b_sap);
    for _ in 30 {
        let _ = randomticks::tick_growth_block(w, r, 14, 4, 30);
    }
    assert(randomticks::is_bamboo_state(world::get_block(w, 14, 4, 30)));
    assert(randomticks::is_bamboo_state(world::get_block(w, 14, 5, 30)));

    // Keep ticking top bamboo until it reaches >= 5 blocks tall
    for _ in 80 {
        var top_y: i32 = 4;
        while top_y < 22 && randomticks::is_bamboo_state(world::get_block(w, 14, top_y + 1, 30)) {
            top_y++;
        }
        let _ = randomticks::tick_growth_block(w, r, 14, top_y, 30);
    }
    assert(randomticks::is_bamboo_state(world::get_block(w, 14, 8, 30)));
    assert(!randomticks::is_bamboo_state(world::get_block(w, 14, 20, 30))); // never exceeds height 16 (y=4..19)

    // 2. Nether wart: grows age 0 -> 3 even with no sky/block light check
    let nw0 = blocks::id_by_state_str("minecraft:nether_wart[age=0]") as u16;
    let nw3 = blocks::id_by_state_str("minecraft:nether_wart[age=3]") as u16;
    world::set_block(w, 18, 3, 30, blocks::SOUL_SAND);
    world::set_block(w, 18, 4, 30, nw0);
    for _ in 120 {
        let _ = randomticks::tick_growth_block(w, r, 18, 4, 30);
    }
    assert(world::get_block(w, 18, 4, 30) == nw3);

    // 3. Cocoa: grows age 0 -> 2 while preserving facing=east
    let cocoa0 = blocks::id_by_state_str("minecraft:cocoa[age=0,facing=east]") as u16;
    let cocoa2 = blocks::id_by_state_str("minecraft:cocoa[age=2,facing=east]") as u16;
    world::set_block(w, 22, 4, 30, cocoa0);
    for _ in 60 {
        let _ = randomticks::tick_growth_block(w, r, 22, 4, 30);
    }
    assert(world::get_block(w, 22, 4, 30) == cocoa2);

    // 4. Sweet berry bush: grows age 0 -> 3 under light >= 9
    let sb0 = blocks::id_by_state_str("minecraft:sweet_berry_bush[age=0]") as u16;
    let sb3 = blocks::id_by_state_str("minecraft:sweet_berry_bush[age=3]") as u16;
    world::set_block(w, 26, 3, 30, blocks::GRASS_BLOCK);
    world::set_block(w, 26, 4, 30, sb0);
    for _ in 80 {
        let _ = randomticks::tick_growth_block(w, r, 26, 4, 30);
    }
    assert(world::get_block(w, 26, 4, 30) == sb3);

    // 5. Sapling: stage=0 -> stage=1 -> tree (oak_log trunk)
    let oak_s0 = blocks::id_by_state_str("minecraft:oak_sapling[stage=0]") as u16;
    let oak_s1 = blocks::id_by_state_str("minecraft:oak_sapling[stage=1]") as u16;
    world::set_block(w, 34, 3, 30, blocks::GRASS_BLOCK);
    world::set_block(w, 34, 4, 30, oak_s0);
    var saw_stage1 = false;
    for _ in 120 {
        let cur = world::get_block(w, 34, 4, 30);
        if cur == oak_s1 { saw_stage1 = true; }
        if cur == blocks::OAK_LOG { break; }
        let _ = randomticks::tick_growth_block(w, r, 34, 4, 30);
    }
    assert(saw_stage1);
    assert(world::get_block(w, 34, 4, 30) == blocks::OAK_LOG);
    assert(world::get_block(w, 34, 3, 30) == blocks::DIRT);
}

fn test_copper_oxidation_stages_and_neighborhood() {
    var w = world::World {};
    init_flat_world(w, 1007);
    var r = rng { 9090 };

    let cop0 = blocks::id_by_name("minecraft:copper_block");
    let cop1 = blocks::id_by_name("minecraft:exposed_copper");
    let cop2 = blocks::id_by_name("minecraft:weathered_copper");
    let cop3 = blocks::id_by_name("minecraft:oxidized_copper");
    let waxed = blocks::id_by_name("minecraft:waxed_copper_block");
    let slab0 = blocks::id_by_state_str("minecraft:cut_copper_slab[type=top,waterlogged=true]") as u16;
    let slab1 = blocks::id_by_state_str("minecraft:exposed_cut_copper_slab[type=top,waterlogged=true]") as u16;

    assert(randomticks::copper_oxidation_stage("minecraft:copper_block") == 0);
    assert(randomticks::copper_oxidation_stage("minecraft:exposed_copper") == 1);
    assert(randomticks::copper_oxidation_stage("minecraft:weathered_copper") == 2);
    assert(randomticks::copper_oxidation_stage("minecraft:oxidized_copper") == 3);
    assert(randomticks::copper_oxidation_stage("minecraft:waxed_copper_block") == -1);
    assert(randomticks::copper_oxidation_stage("minecraft:copper_ore") == -1);

    // State preservation across oxidation stages
    let next_slab, sok = randomticks::next_copper_oxidation_state(slab0);
    assert(sok && next_slab == slab1);

    // Isolated unaffected copper: chance = 1.0^2 * 0.75 = 0.75
    world::set_block(w, 10, 8, 10, cop0);
    assert(approx_eq(randomticks::copper_oxidation_chance(w, 10, 8, 10, 0), 0.75));

    // Exposed copper adjacent to unaffected copper (Manhattan dist 1 <= 4) -> blocked (chance == 0.0)!
    world::set_block(w, 11, 8, 10, cop1);
    assert(approx_eq(randomticks::copper_oxidation_chance(w, 11, 8, 10, 1), 0.0));
    for _ in 200 {
        let _ = randomticks::tick_growth_block(w, r, 11, 8, 10);
    }
    assert(world::get_block(w, 11, 8, 10) == cop1);

    // Isolated copper block oxidizes through all 4 stages (unaffected -> exposed -> weathered -> oxidized)
    world::set_block(w, 30, 8, 30, cop0);
    for _ in 600 {
        let _ = randomticks::tick_growth_block(w, r, 30, 8, 30);
    }
    assert(world::get_block(w, 30, 8, 30) == cop3);
    let _ = cop2;

    // Waxed copper never oxidizes
    world::set_block(w, 36, 8, 30, waxed);
    for _ in 300 {
        let _ = randomticks::tick_growth_block(w, r, 36, 8, 30);
    }
    assert(world::get_block(w, 36, 8, 30) == waxed);
}

fn run_all() {
    print("=== BP4+BP5 Crop & Plant Random-Tick Parity Tests ===");
    test_crop_growth_speed_formula();
    test_light_gate_and_crop_variants();
    test_melon_and_pumpkin_stems();
    test_farmland_hydration_drying_and_trampling();
    test_sugar_cane_and_cactus_16_tick_age();
    test_bamboo_nether_wart_cocoa_berries_sapling();
    test_copper_oxidation_stages_and_neighborhood();
    print("=== BP4+BP5 ALL TESTS PASSED ===");
}
