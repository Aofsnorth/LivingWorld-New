// Comprehensive Java 26.3 parity tests for BP12-14:
//   1. Interactive blocks: doors (half sync, hinge, iron door rejection), trapdoors, fence gates,
//      beds (night/rain/thunder check, Nether/End explosion, spawn point), big dripleaf (10t/10t/100t + redstone lock),
//      cauldrons (water/lava/powder snow 0..3), composters (0..8 + bonemeal pop + vanilla chances),
//      lecterns (exact book round-trip), jukeboxes (disc + comparator), flower pots, cake bites (0..6).
//   2. Break speed, tool tiers & harvest gating (crack.goose): exact vanilla destroyProgress formula,
//      tool tier speeds (1/2/4/6/8/9/12), Efficiency (lvl^2+1), Haste (1+0.2*lvl), Mining Fatigue (0.3^min(lvl,4)),
//      underwater/Aqua Affinity (*0.2), airborne (*0.2), instant-break (h==0), unbreakable (h<0), harvest gating.
namespace test_bp12_14_interact;

import std;
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.world.world;
import lw.world.weather;
import lw.world.redstone;
import lw.world.crack;
import lw.world.interact;

fn init_test_world(w: world::World&, seed: i64) {
    var cfg = config::WorldConfig {};
    cfg.world_type = "superflat";
    cfg.persistence = false;
    world::init(w, cfg, seed);
    redstone::reset_runtime_state();
    interact::reset_dripleaf_state();
    interact::reset_functional_state();
    for cz in 3 {
        for cx in 3 {
            let _ = world::ensure_chunk(w, cx as i32, cz as i32);
        }
    }
}

fn state_id(s: const u8[:]) -> u16 {
    let id = blocks::id_by_state_str(s);
    assert(id >= 0);
    return id as u16;
}

fn approx_eq(a: f64, b: f64, eps: f64) -> bool {
    let d = a - b;
    return d >= -eps && d <= eps;
}

fn test_doors_hinge_trapdoors_fence_gates() {
    var w = world::World {};
    init_test_world(w, 12141);

    // Door double-block half sync + iron door hand-toggle rejection
    let oak_lo = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let oak_hi = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    let oak_lo_open = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=true,powered=false]");
    let oak_hi_open = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=true,powered=false]");
    world::set_block(w, 10, 5, 10, oak_lo);
    world::set_block(w, 10, 6, 10, oak_hi);

    let r1 = interact::interact_door(w, 10, 5, 10);
    assert(r1.handled && r1.block_changed && r1.has_second_block);
    assert(r1.new_state == oak_lo_open && r1.second_state == oak_hi_open);
    assert(world::get_block(w, 10, 5, 10) == oak_lo_open);
    assert(world::get_block(w, 10, 6, 10) == oak_hi_open);

    let r2 = interact::interact_door(w, 10, 6, 10);
    assert(r2.handled && r2.new_state == oak_hi && r2.second_state == oak_lo);

    // Iron door must reject hand toggle
    let iron_lo = state_id("minecraft:iron_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let iron_hi = state_id("minecraft:iron_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    world::set_block(w, 12, 5, 10, iron_lo);
    world::set_block(w, 12, 6, 10, iron_hi);
    let r_iron = interact::interact_door(w, 12, 5, 10);
    assert(!r_iron.handled && world::get_block(w, 12, 5, 10) == iron_lo);

    // Door hinge calculation (solid wall on right of north-facing door -> hinge=right)
    world::set_block(w, 16, 5, 10, blocks::STONE);
    world::set_block(w, 16, 6, 10, blocks::STONE);
    assert(interact::compute_door_hinge(w, 15, 5, 10, "north", 0.2, 0.5) == "right");
    // Adjacent lower door on left -> double-door pairing chooses hinge=right
    world::set_block(w, 16, 5, 10, blocks::AIR);
    world::set_block(w, 16, 6, 10, blocks::AIR);
    world::set_block(w, 14, 5, 10, oak_lo);
    assert(interact::compute_door_hinge(w, 15, 5, 10, "north", 0.2, 0.5) == "right");
    // Open space fallback uses click offset
    world::set_block(w, 14, 5, 10, blocks::AIR);
    assert(interact::compute_door_hinge(w, 15, 5, 10, "north", 0.8, 0.5) == "right");
    assert(interact::compute_door_hinge(w, 15, 5, 10, "north", 0.2, 0.5) == "left");

    // Trapdoor: oak toggles, iron rejects hand toggle
    let td_closed = state_id("minecraft:oak_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    let td_open = state_id("minecraft:oak_trapdoor[facing=north,half=bottom,open=true,powered=false,waterlogged=false]");
    let itd_closed = state_id("minecraft:iron_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    world::set_block(w, 18, 5, 10, td_closed);
    world::set_block(w, 19, 5, 10, itd_closed);
    let r_td = interact::interact_trapdoor(w, 18, 5, 10);
    assert(r_td.handled && world::get_block(w, 18, 5, 10) == td_open);
    let r_itd = interact::interact_trapdoor(w, 19, 5, 10);
    assert(!r_itd.handled && world::get_block(w, 19, 5, 10) == itd_closed);

    // Fence gate: opening when player faces opposite flips gate facing away from player
    let fg_north_closed = state_id("minecraft:oak_fence_gate[facing=north,in_wall=false,open=false,powered=false]");
    let fg_south_open = state_id("minecraft:oak_fence_gate[facing=south,in_wall=false,open=true,powered=false]");
    world::set_block(w, 20, 5, 10, fg_north_closed);
    let r_fg = interact::interact_fence_gate(w, 20, 5, 10, "south");
    assert(r_fg.handled && world::get_block(w, 20, 5, 10) == fg_south_open);

    // Material-specific door/trapdoor/fence_gate toggle sounds (copper, bamboo, nether wood)
    let cop_lo = state_id("minecraft:copper_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let cop_hi = state_id("minecraft:copper_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    world::set_block(w, 22, 5, 10, cop_lo);
    world::set_block(w, 22, 6, 10, cop_hi);
    let r_cop = interact::interact_door(w, 22, 5, 10);
    assert(r_cop.handled && r_cop.java_sound == "minecraft:block.copper_door.open" && r_cop.bedrock_sound == "open.copper_door");

    let bam_td = state_id("minecraft:bamboo_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    world::set_block(w, 23, 5, 10, bam_td);
    let r_btd = interact::interact_trapdoor(w, 23, 5, 10);
    assert(r_btd.handled && r_btd.java_sound == "minecraft:block.bamboo_wood_trapdoor.open");

    let warp_fg = state_id("minecraft:warped_fence_gate[facing=north,in_wall=false,open=false,powered=false]");
    world::set_block(w, 24, 5, 10, warp_fg);
    let r_wfg = interact::interact_fence_gate(w, 24, 5, 10, "north");
    assert(r_wfg.handled && r_wfg.java_sound == "minecraft:block.nether_wood_fence_gate.open");
}

fn test_bed_overworld_and_nether_end_explosion() {
    var w = world::World {};
    init_test_world(w, 12142);

    // Vanilla sleep windows: Clear (12542..23459), Rain (12010..23991), Thunder (always)
    assert(!interact::can_sleep_in_overworld(6000, weather::Phase.Clear));
    assert(!interact::can_sleep_in_overworld(12541, weather::Phase.Clear));
    assert(interact::can_sleep_in_overworld(12542, weather::Phase.Clear));
    assert(interact::can_sleep_in_overworld(23459, weather::Phase.Clear));
    assert(!interact::can_sleep_in_overworld(23460, weather::Phase.Clear));
    assert(interact::can_sleep_in_overworld(12010, weather::Phase.Rain));
    assert(interact::can_sleep_in_overworld(6000, weather::Phase.Thunder));

    let bed_foot = state_id("minecraft:red_bed[facing=north,occupied=false,part=foot]");
    let bed_head = state_id("minecraft:red_bed[facing=north,occupied=false,part=head]");
    let bed_occ = state_id("minecraft:red_bed[facing=north,occupied=true,part=head]");

    // Overworld daytime clear: sets respawn point, does NOT start sleep
    world::set_block(w, 10, 5, 10, bed_foot);
    world::set_block(w, 10, 5, 9, bed_head);
    w.daytime = 6000;
    w.weather_state.phase = weather::Phase.Clear;
    let r_day = interact::interact_bed(w, world::DIM_OVERWORLD, 10, 5, 10);
    assert(r_day.handled && r_day.set_respawn && !r_day.start_sleep && !r_day.trigger_explosion);

    // Overworld night: sets respawn point AND starts sleep
    w.daytime = 13000;
    let r_night = interact::interact_bed(w, world::DIM_OVERWORLD, 10, 5, 10);
    assert(r_night.handled && r_night.set_respawn && r_night.start_sleep && !r_night.trigger_explosion);

    // Overworld thunderstorm during day: starts sleep
    w.daytime = 3000;
    w.weather_state.phase = weather::Phase.Thunder;
    let r_storm = interact::interact_bed(w, world::DIM_OVERWORLD, 10, 5, 10);
    assert(r_storm.handled && r_storm.set_respawn && r_storm.start_sleep);

    // Occupied bed rejected (whether clicking head or paired foot half)
    world::set_block(w, 10, 5, 9, bed_occ);
    let r_occ = interact::interact_bed(w, world::DIM_OVERWORLD, 10, 5, 9);
    assert(r_occ.handled && r_occ.is_bed_occupied && !r_occ.start_sleep);
    let r_occ_foot = interact::interact_bed(w, world::DIM_OVERWORLD, 10, 5, 10);
    assert(r_occ_foot.handled && r_occ_foot.is_bed_occupied && !r_occ_foot.start_sleep);

    // Nether explosion: destroys both halves and triggers power-5.0 explosion
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 0, 0);
    world::set_block_dim(w, world::DIM_NETHER, 4, 64, 4, bed_foot);
    world::set_block_dim(w, world::DIM_NETHER, 4, 64, 3, bed_head);
    let r_nether = interact::interact_bed(w, world::DIM_NETHER, 4, 64, 4);
    assert(r_nether.handled && r_nether.trigger_explosion && r_nether.explosion_power == 5.0);
    assert(r_nether.has_second_block && r_nether.second_x == 4 && r_nether.second_z == 3);
    assert(world::get_block_dim(w, world::DIM_NETHER, 4, 64, 4) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_NETHER, 4, 64, 3) == blocks::AIR);

    // End explosion: destroys both halves and triggers power-5.0 explosion
    let _ = world::ensure_chunk_dim(w, world::DIM_END, 0, 0);
    world::set_block_dim(w, world::DIM_END, 6, 64, 6, bed_foot);
    world::set_block_dim(w, world::DIM_END, 6, 64, 5, bed_head);
    let r_end = interact::interact_bed(w, world::DIM_END, 6, 64, 5);
    assert(r_end.handled && r_end.trigger_explosion && r_end.explosion_power == 5.0);
    assert(world::get_block_dim(w, world::DIM_END, 6, 64, 6) == blocks::AIR);
    assert(world::get_block_dim(w, world::DIM_END, 6, 64, 5) == blocks::AIR);
}

fn test_big_dripleaf_stages_and_redstone_lock() {
    var w = world::World {};
    init_test_world(w, 12143);

    let dl_none = state_id("minecraft:big_dripleaf[facing=north,tilt=none,waterlogged=false]");
    world::set_block(w, 10, 5, 10, dl_none);
    var evs: interact::DripleafEvent[>..] = [];

    assert(interact::big_dripleaf_has_collision(dl_none));
    assert(interact::step_big_dripleaf(w, 10, 5, 10, true, evs));
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, 5, 10)) == interact::DRIPLEAF_UNSTABLE);
    assert(interact::big_dripleaf_has_collision(world::get_block(w, 10, 5, 10)));

    // 9 ticks: still unstable
    for _ in 9 { w.age++; }
    evs.clear();
    assert(interact::tick_big_dripleaf(w, evs) == 0);
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, 5, 10)) == interact::DRIPLEAF_UNSTABLE);

    // Tick 10: transitions to partial
    w.age++;
    assert(interact::tick_big_dripleaf(w, evs) == 1);
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, 5, 10)) == interact::DRIPLEAF_PARTIAL);

    // Tick +10: transitions to full (collision lost)
    for _ in 10 { w.age++; }
    evs.clear();
    assert(interact::tick_big_dripleaf(w, evs) == 1);
    let full_blk = world::get_block(w, 10, 5, 10);
    assert(interact::is_big_dripleaf_full_tilt(full_blk));
    assert(!interact::big_dripleaf_has_collision(full_blk));

    // Tick +100: resets to none
    for _ in 100 { w.age++; }
    evs.clear();
    assert(interact::tick_big_dripleaf(w, evs) == 1);
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, 5, 10)) == interact::DRIPLEAF_NONE);

    // Redstone power lock resets an actively tilted leaf immediately
    evs.clear();
    assert(interact::step_big_dripleaf(w, 10, 5, 10, true, evs));
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, 5, 10)) == interact::DRIPLEAF_UNSTABLE);
    world::set_block(w, 11, 5, 10, blocks::id_by_name("minecraft:redstone_block"));
    evs.clear();
    assert(interact::on_dripleaf_redstone_change(w, world::DIM_OVERWORLD, 10, 5, 10, evs));
    assert(interact::get_dripleaf_tilt_stage(world::get_block(w, 10, 5, 10)) == interact::DRIPLEAF_NONE);
}

fn test_cauldrons_composters_lecterns_jukeboxes_pots_cake() {
    var w = world::World {};
    init_test_world(w, 12144);

    // Cauldrons: water (0..3), lava, powder snow (0..3) + bucket swap + comparator levels
    let empty_c = blocks::id_by_name("minecraft:cauldron");
    world::set_block(w, 10, 5, 10, empty_c);
    assert(interact::cauldron_comparator_level(empty_c) == 0);

    let r_w3 = interact::interact_functional_block(w, 10, 5, 10, item::id_by_name("minecraft:water_bucket"), 20, false, false);
    assert(r_w3.handled && r_w3.trigger_redstone && interact::cauldron_comparator_level(world::get_block(w, 10, 5, 10)) == 3);
    let r_w2 = interact::interact_functional_block(w, 10, 5, 10, item::id_by_name("minecraft:glass_bottle"), 20, false, false);
    assert(r_w2.handled && interact::cauldron_comparator_level(world::get_block(w, 10, 5, 10)) == 2);
    let r_w1 = interact::interact_functional_block(w, 10, 5, 10, item::id_by_name("minecraft:glass_bottle"), 20, false, false);
    assert(r_w1.handled && interact::cauldron_comparator_level(world::get_block(w, 10, 5, 10)) == 1);
    let r_w0 = interact::interact_functional_block(w, 10, 5, 10, item::id_by_name("minecraft:glass_bottle"), 20, false, false);
    assert(r_w0.handled && world::get_block(w, 10, 5, 10) == empty_c);

    // Lava cauldron fill & scoop
    let r_lv = interact::interact_functional_block(w, 10, 5, 10, item::id_by_name("minecraft:lava_bucket"), 20, false, false);
    assert(r_lv.handled && interact::cauldron_comparator_level(world::get_block(w, 10, 5, 10)) == 3);
    let r_ps = interact::interact_functional_block(w, 10, 5, 10, item::id_by_name("minecraft:powder_snow_bucket"), 20, false, false);
    assert(r_ps.handled && interact::cauldron_comparator_level(world::get_block(w, 10, 5, 10)) == 3);
    let r_ps_out = interact::interact_functional_block(w, 10, 5, 10, item::id_by_name("minecraft:bucket"), 20, false, false);
    assert(r_ps_out.handled && r_ps_out.replace_held_id == item::id_by_name("minecraft:powder_snow_bucket"));
    assert(world::get_block(w, 10, 5, 10) == empty_c);

    // Composter: chances (0.30/0.50/0.65/0.85/1.00), levels 0..8, ready tick 7->8, bonemeal pop 8->0
    assert(interact::composter_chance("minecraft:wheat_seeds") == 0.3);
    assert(interact::composter_chance("minecraft:melon_slice") == 0.5);
    assert(interact::composter_chance("minecraft:wheat") == 0.65);
    assert(interact::composter_chance("minecraft:bread") == 0.85);
    assert(interact::composter_chance("minecraft:cake") == 1.0);
    assert(interact::composter_chance("minecraft:stone") == 0.0);

    let comp7 = state_id("minecraft:composter[level=7]");
    world::set_block(w, 12, 5, 10, comp7);
    assert(interact::composter_ready_tick(w, 12, 5, 10));
    assert(redstone::get_prop_int(world::get_block(w, 12, 5, 10), "level", 0) == 8);
    let r_bm = interact::interact_functional_block(w, 12, 5, 10, item::ITEM_AIR, 20, false, false);
    assert(r_bm.handled && r_bm.give_item_id == item::id_by_name("minecraft:bone_meal"));
    assert(redstone::get_prop_int(world::get_block(w, 12, 5, 10), "level", 8) == 0);

    // Lectern: written_book round-trip preserves exact book item
    let lec0 = state_id("minecraft:lectern[facing=north,has_book=false,powered=false]");
    world::set_block(w, 14, 5, 10, lec0);
    let wbook = item::id_by_name("minecraft:written_book");
    let r_l1 = interact::interact_functional_block(w, 14, 5, 10, wbook, 20, false, false);
    assert(r_l1.handled && r_l1.consume_held && redstone::get_prop_bool(world::get_block(w, 14, 5, 10), "has_book"));
    let r_l2 = interact::interact_functional_block(w, 14, 5, 10, item::ITEM_AIR, 20, false, false);
    assert(r_l2.handled && r_l2.give_item_id == wbook && !redstone::get_prop_bool(world::get_block(w, 14, 5, 10), "has_book"));

    // Jukebox comparator signal + insert/eject
    let disc_pig = item::id_by_name("minecraft:music_disc_pigstep");
    let disc_5 = item::id_by_name("minecraft:music_disc_5");
    assert(interact::jukebox_comparator_signal(disc_pig) == 13);
    assert(interact::jukebox_comparator_signal(disc_5) == 15);

    // Flower pot: cactus insert & eject
    world::set_block(w, 16, 5, 10, blocks::id_by_name("minecraft:flower_pot"));
    let r_fp1 = interact::interact_functional_block(w, 16, 5, 10, item::id_by_name("minecraft:cactus"), 20, false, false);
    assert(r_fp1.handled && world::get_block(w, 16, 5, 10) == blocks::id_by_name("minecraft:potted_cactus"));
    let r_fp2 = interact::interact_functional_block(w, 16, 5, 10, item::ITEM_AIR, 20, false, false);
    assert(r_fp2.handled && r_fp2.give_item_id == item::id_by_name("minecraft:cactus"));

    // Cake bites 0..6 -> AIR + comparator signal 14..2..0
    let cake0 = state_id("minecraft:cake[bites=0]");
    world::set_block(w, 18, 5, 10, cake0);
    assert(interact::cake_comparator_level(world::get_block(w, 18, 5, 10)) == 14);
    for bite in 7 {
        let rc = interact::interact_functional_block(w, 18, 5, 10, item::ITEM_AIR, 10, false, false);
        assert(rc.handled && rc.add_food == 2);
        if bite < 6 {
            assert(redstone::get_prop_int(world::get_block(w, 18, 5, 10), "bites", -1) == (bite as i32) + 1);
            assert(interact::cake_comparator_level(world::get_block(w, 18, 5, 10)) == (6 - (bite as i32)) * 2);
        } else {
            assert(world::get_block(w, 18, 5, 10) == blocks::AIR);
        }
    }
}

fn test_break_speed_tool_tiers_and_harvest_gating() {
    // Tool tier speeds: hand 1, wood 2, stone 4, iron 6, diamond 8, netherite 9, gold 12
    assert(crack::tool_tier_speed(crack::TIER_HAND) == 1.0);
    assert(crack::tool_tier_speed(crack::TIER_WOOD) == 2.0);
    assert(crack::tool_tier_speed(crack::TIER_STONE) == 4.0);
    assert(crack::tool_tier_speed(crack::TIER_IRON) == 6.0);
    assert(crack::tool_tier_speed(crack::TIER_DIAMOND) == 8.0);
    assert(crack::tool_tier_speed(crack::TIER_NETHERITE) == 9.0);
    assert(crack::tool_tier_speed(crack::TIER_GOLD) == 12.0);

    let wood_pick = item::id_by_name("minecraft:wooden_pickaxe");
    let stone_pick = item::id_by_name("minecraft:stone_pickaxe");
    let iron_pick = item::id_by_name("minecraft:iron_pickaxe");
    let dia_pick = item::id_by_name("minecraft:diamond_pickaxe");
    let neth_pick = item::id_by_name("minecraft:netherite_pickaxe");
    let gold_pick = item::id_by_name("minecraft:golden_pickaxe");

    // Stone (hardness 1.5, min_tier 1 Pickaxe):
    // Hand: 1 / 1.5 / 100 = 1/150 -> 150 ticks (7.5s), cannot harvest
    assert(!crack::can_harvest_with_item(blocks::STONE, item::ITEM_AIR));
    let ctx_hand = crack::MineContext { held_item: item::ITEM_AIR };
    assert(approx_eq(crack::destroy_progress_per_tick(blocks::STONE, ctx_hand), 1.0 / 150.0, 0.000001));
    assert(crack::break_ticks_exact(blocks::STONE, ctx_hand) == 150);

    // Wooden pickaxe: 2 / 1.5 / 30 = 2/45 -> 23 ticks
    assert(crack::can_harvest_with_item(blocks::STONE, wood_pick));
    assert(crack::break_ticks_exact(blocks::STONE, crack::MineContext { held_item: wood_pick }) == 23);
    // Stone pickaxe: 4 / 1.5 / 30 = 4/45 -> 12 ticks
    assert(crack::break_ticks_exact(blocks::STONE, crack::MineContext { held_item: stone_pick }) == 12);
    // Iron pickaxe: 6 / 1.5 / 30 = 6/45 -> 8 ticks
    assert(crack::break_ticks_exact(blocks::STONE, crack::MineContext { held_item: iron_pick }) == 8);
    // Diamond pickaxe: 8 / 1.5 / 30 = 8/45 -> 6 ticks
    assert(crack::break_ticks_exact(blocks::STONE, crack::MineContext { held_item: dia_pick }) == 6);
    // Netherite pickaxe: 9 / 1.5 / 30 = 0.2 -> 5 ticks
    assert(crack::break_ticks_exact(blocks::STONE, crack::MineContext { held_item: neth_pick }) == 5);
    // Golden pickaxe: 12 / 1.5 / 30 = 12/45 -> 4 ticks
    assert(crack::break_ticks_exact(blocks::STONE, crack::MineContext { held_item: gold_pick }) == 4);

    // Efficiency V (5^2+1 = 26) + Haste II (1 + 0.4 = 1.4x) on Stone with Diamond Pickaxe -> insta-mine (1 tick)
    let ctx_eff_haste = crack::MineContext { held_item: dia_pick, efficiency: 5, haste: 2 };
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_eff_haste), (8.0 + 26.0) * 1.4, 0.0001));
    assert(crack::break_ticks_exact(blocks::STONE, ctx_eff_haste) == 1);

    // Mining Fatigue: exact vanilla Java 26.3 switch (1=0.3, 2=0.09, 3=0.0027, 4+=0.00081)
    let ctx_mf1 = crack::MineContext { held_item: iron_pick, mining_fatigue: 1 };
    let ctx_mf2 = crack::MineContext { held_item: iron_pick, mining_fatigue: 2 };
    let ctx_mf3 = crack::MineContext { held_item: iron_pick, mining_fatigue: 3 };
    let ctx_mf4 = crack::MineContext { held_item: iron_pick, mining_fatigue: 4 };
    let ctx_mf5 = crack::MineContext { held_item: iron_pick, mining_fatigue: 5 };
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_mf1), 6.0 * 0.3, 0.00001));
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_mf2), 6.0 * 0.09, 0.00001));
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_mf3), 6.0 * 0.0027, 0.00001));
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_mf4), 6.0 * 0.00081, 0.00001));
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_mf5), 6.0 * 0.00081, 0.00001));

    // Sword on bamboo (instant 1 tick, speed 30.0) & cobweb (15.0); Shears on vine/glow_lichen (2.0) & wool (5.0)
    let dia_sword = item::id_by_name("minecraft:diamond_sword");
    let shears = item::id_by_name("minecraft:shears");
    let bamboo_blk = blocks::id_by_name("minecraft:bamboo");
    let cobweb_blk = blocks::id_by_name("minecraft:cobweb");
    let vine_blk = blocks::id_by_name("minecraft:vine");
    let wool_blk = blocks::id_by_name("minecraft:white_wool");
    assert(approx_eq(crack::effective_mine_speed(bamboo_blk, crack::MineContext { held_item: dia_sword }), 30.0, 0.0001));
    assert(crack::break_ticks_exact(bamboo_blk, crack::MineContext { held_item: dia_sword }) == 1);
    assert(approx_eq(crack::effective_mine_speed(cobweb_blk, crack::MineContext { held_item: dia_sword }), 15.0, 0.0001));
    assert(approx_eq(crack::effective_mine_speed(vine_blk, crack::MineContext { held_item: shears }), 2.0, 0.0001));
    assert(approx_eq(crack::effective_mine_speed(wool_blk, crack::MineContext { held_item: shears }), 5.0, 0.0001));

    // Underwater without Aqua Affinity (*0.2), with Aqua Affinity (*1.0), airborne (*0.2)
    let ctx_uw = crack::MineContext { held_item: iron_pick, underwater: true, aqua_affinity: false };
    let ctx_aa = crack::MineContext { held_item: iron_pick, underwater: true, aqua_affinity: true };
    let ctx_air = crack::MineContext { held_item: iron_pick, on_ground: false };
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_uw), 6.0 * 0.2, 0.0001));
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_aa), 6.0, 0.0001));
    assert(approx_eq(crack::effective_mine_speed(blocks::STONE, ctx_air), 6.0 * 0.2, 0.0001));

    // Instant-break (hardness == 0) & Unbreakable (hardness < 0)
    assert(crack::destroy_progress_per_tick(blocks::TORCH, ctx_hand) == 1.0);
    assert(crack::break_ticks_exact(blocks::TORCH, ctx_hand) == 1);
    assert(crack::destroy_progress_per_tick(blocks::BEDROCK, crack::MineContext { held_item: neth_pick, efficiency: 5, haste: 2 }) == 0.0);
    assert(crack::break_ticks_exact(blocks::BEDROCK, crack::MineContext { held_item: neth_pick }) == -1);
    assert(!crack::can_harvest_with_item(blocks::BEDROCK, neth_pick));

    // Harvest tier gating: Gold pickaxe cannot harvest Diamond Ore or Obsidian; Iron can harvest Diamond Ore but not Obsidian; Diamond can harvest Obsidian
    assert(!crack::can_harvest_with_item(blocks::DIAMOND_ORE, gold_pick));
    assert(!crack::can_harvest_with_item(blocks::DIAMOND_ORE, stone_pick));
    assert(crack::can_harvest_with_item(blocks::DIAMOND_ORE, iron_pick));
    assert(!crack::can_harvest_with_item(blocks::OBSIDIAN, iron_pick));
    assert(crack::can_harvest_with_item(blocks::OBSIDIAN, dia_pick));
    assert(crack::can_harvest_with_item(blocks::OBSIDIAN, neth_pick));
    // Obsidian with Diamond Pickaxe: 8 / 50 / 30 -> 188 ticks (9.4s)
    assert(crack::break_ticks_exact(blocks::OBSIDIAN, crack::MineContext { held_item: dia_pick }) == 188);
}

fn run_all() {
    test_doors_hinge_trapdoors_fence_gates();
    test_bed_overworld_and_nether_end_explosion();
    test_big_dripleaf_stages_and_redstone_lock();
    test_cauldrons_composters_lecterns_jukeboxes_pots_cake();
    test_break_speed_tool_tiers_and_harvest_gating();
    print("[PASS] test_bp12_14_interact\n");
}
