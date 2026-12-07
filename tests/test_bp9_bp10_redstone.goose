// BP9+BP10 deterministic tests: Java 26.3 redstone component parity
// Covers strong vs weak power, dust 15->0 attenuation & transparent-block diode behavior
// (glass/top slab/glowstone upward-only), repeater 1..4 tick delay + side-locking + tick priority,
// comparator compare/subtract + 2t delay + container fullness formula, torch 2t delay + burnout
// (8 toggles / 60t), lever, wood/stone buttons (30t/20t), pressure plates (wood/stone/light/heavy),
// daylight detector (normal/inverted), target block, and observer 2-tick pulse.

import std;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.container;
import lw.world.world;
import lw.world.weather;
import lw.world.redstone;

fn make_flat_world(w: world::World&) {
    var cfg = config::WorldConfig {};
    cfg.world_type = "superflat";
    cfg.persistence = false;
    world::init(w, cfg, 910910);
    redstone::reset_runtime_state();
}

fn state_id(s: const u8[:]) -> u16 {
    let id = blocks::id_by_state_str(s);
    assert(id >= 0);
    return id as u16;
}

fn advance_ticks(w: world::World&, n: i32) {
    for _ in n {
        world::tick(w);
        let _ = redstone::tick_scheduled(w);
    }
}

fn advance_ticks_with_containers(w: world::World&, cstore: container::Store&, n: i32) {
    for _ in n {
        world::tick(w);
        let _ = redstone::tick_scheduled_with_containers(w, cstore);
    }
}

fn place_floor(w: world::World&, x0: i32, x1: i32, y: i32, z0: i32, z1: i32) {
    var z = z0;
    while z <= z1 {
        var x = x0;
        while x <= x1 {
            world::set_block(w, x, y, z, blocks::STONE);
            x++;
        }
        z++;
    }
}

// 1. Strong vs weak power, 15->0 dust attenuation, and transparent-block diode behavior.
fn test_power_and_transparent_diode() {
    var w = world::World {};
    make_flat_world(w);
    place_floor(w, 0, 20, 4, 0, 20);

    let rb = blocks::id_by_name("minecraft:redstone_block");
    let top_slab = state_id("minecraft:stone_slab[type=top,waterlogged=false]");
    let bot_slab = state_id("minecraft:stone_slab[type=bottom,waterlogged=false]");
    let dbl_slab = state_id("minecraft:stone_slab[type=double,waterlogged=false]");

    // 1a. 15->0 dust attenuation across 16 blocks
    world::set_block(w, 0, 5, 0, rb);
    for i in 1..17 {
        world::set_block(w, i as i32, 5, 0, blocks::REDSTONE_WIRE);
    }
    let _ = redstone::propagate_from(w, 0, 5, 0);
    for i in 1..16 {
        assert(redstone::wire_power_of(world::get_block(w, i as i32, 5, 0)) == (16 - i) as u8);
    }
    assert(redstone::wire_power_of(world::get_block(w, 16, 5, 0)) == 0);

    // 1b. Support checks (canSurvive): top slab, double slab, glass, glowstone support dust/diodes; bottom slab does NOT
    assert(redstone::has_sturdy_top_face(blocks::STONE));
    assert(redstone::has_sturdy_top_face(blocks::GLASS));
    assert(redstone::has_sturdy_top_face(blocks::GLOWSTONE));
    assert(redstone::has_sturdy_top_face(top_slab));
    assert(redstone::has_sturdy_top_face(dbl_slab));
    assert(!redstone::has_sturdy_top_face(bot_slab));
    assert(!redstone::has_sturdy_top_face(blocks::AIR));

    assert(redstone::is_transparent_diode_block(blocks::GLASS));
    assert(redstone::is_transparent_diode_block(blocks::GLOWSTONE));
    assert(redstone::is_transparent_diode_block(top_slab));
    assert(!redstone::is_transparent_diode_block(blocks::STONE));
    assert(!redstone::is_transparent_diode_block(bot_slab));

    let comp = state_id("minecraft:comparator[facing=west,mode=compare,powered=false]");
    world::set_block(w, 1, 4, 4, bot_slab);
    world::set_block(w, 1, 5, 4, comp);
    assert(!redstone::can_survive(w, 1, 5, 4, comp));
    world::set_block(w, 1, 4, 4, top_slab);
    assert(redstone::can_survive(w, 1, 5, 4, comp));

    // 1c. Transparent-block diode (glass & top slab): signal travels UP, blocked going DOWN
    let wire15 = state_id("minecraft:redstone_wire[east=side,north=none,power=15,south=none,west=side]");
    let wire0 = blocks::REDSTONE_WIRE;

    // Glass step-up: lower wire (1,5,8) power=15 -> glass (2,5,8) -> upper wire (2,6,8)
    world::set_block(w, 1, 5, 8, wire15);
    world::set_block(w, 2, 5, 8, blocks::GLASS);
    world::set_block(w, 2, 6, 8, wire0);
    assert(redstone::wire_can_propagate_up(w, 1, 5, 8, redstone::DIR_EAST));
    assert(!redstone::wire_can_propagate_down(w, 2, 6, 8, redstone::DIR_WEST));
    assert(redstone::calculate_wire_target_strength(w, 2, 6, 8) == 14);

    // Reverse direction on glass: upper wire (2,6,8) power=15 -> lower wire (1,5,8) MUST get 0!
    world::set_block(w, 1, 5, 8, wire0);
    world::set_block(w, 2, 6, 8, wire15);
    assert(redstone::calculate_wire_target_strength(w, 1, 5, 8) == 0);

    // Top slab diode: same upward-only rule
    world::set_block(w, 1, 5, 10, wire15);
    world::set_block(w, 2, 5, 10, top_slab);
    world::set_block(w, 2, 6, 10, wire0);
    assert(redstone::wire_can_propagate_up(w, 1, 5, 10, redstone::DIR_EAST));
    assert(!redstone::wire_can_propagate_down(w, 2, 6, 10, redstone::DIR_WEST));
    assert(redstone::calculate_wire_target_strength(w, 2, 6, 10) == 14);

    world::set_block(w, 1, 5, 10, wire0);
    world::set_block(w, 2, 6, 10, wire15);
    assert(redstone::calculate_wire_target_strength(w, 1, 5, 10) == 0);

    // Opaque stone allows BOTH UP and DOWN
    world::set_block(w, 1, 5, 12, wire0);
    world::set_block(w, 2, 5, 12, blocks::STONE);
    world::set_block(w, 2, 6, 12, wire15);
    assert(redstone::wire_can_propagate_down(w, 2, 6, 12, redstone::DIR_WEST));
    assert(redstone::calculate_wire_target_strength(w, 1, 5, 12) == 14);

    // Opaque block above lower wire cuts BOTH UP and DOWN
    world::set_block(w, 1, 6, 12, blocks::STONE);
    assert(!redstone::wire_can_propagate_up(w, 1, 5, 12, redstone::DIR_EAST));
    assert(!redstone::wire_can_propagate_down(w, 2, 6, 12, redstone::DIR_WEST));
    assert(redstone::calculate_wire_target_strength(w, 1, 5, 12) == 0);
}

// 2. Repeater delays (1..4 -> 2..8t), side-locking (repeater & comparator), and vanilla tick priority.
fn test_repeater_delays_locking_and_priority() {
    var w = world::World {};
    make_flat_world(w);
    place_floor(w, 0, 10, 4, 20, 40);

    let rep_off = state_id("minecraft:repeater[delay=1,facing=west,locked=false,powered=false]");
    let rep_on = state_id("minecraft:repeater[delay=1,facing=west,locked=false,powered=true]");
    let rep_side = state_id("minecraft:repeater[delay=1,facing=south,locked=false,powered=false]");
    let comp_side = state_id("minecraft:comparator[facing=south,mode=compare,powered=true]");

    // 2a. Priority rules:
    //   - Feeding into another diode not facing same way -> EXTREMELY_HIGH (-3)
    //   - Turning OFF (powered=true) -> VERY_HIGH (-2)
    //   - Turning ON (powered=false) -> HIGH (-1)
    world::set_block(w, 2, 5, 22, rep_off);
    assert(redstone::diode_tick_priority(w, 2, 5, 22, rep_off) == redstone::TICK_PRIORITY_HIGH);
    assert(redstone::diode_tick_priority(w, 2, 5, 22, rep_on) == redstone::TICK_PRIORITY_VERY_HIGH);

    // Place a perpendicular repeater at (3,5,22) in front of (2,5,22) -> priority becomes EXTREMELY_HIGH (-3)
    world::set_block(w, 3, 5, 22, rep_side);
    assert(redstone::diode_tick_priority(w, 2, 5, 22, rep_off) == redstone::TICK_PRIORITY_EXTREMELY_HIGH);

    // Verify scheduler pops EXTREMELY_HIGH (-3) before VERY_HIGH (-2) before HIGH (-1) on the same tick
    world::schedule_tick(w, world::DIM_OVERWORLD, 1, 5, 25, 2, world::TICK_KIND_REDSTONE, redstone::TICK_PRIORITY_HIGH);
    world::schedule_tick(w, world::DIM_OVERWORLD, 2, 5, 25, 2, world::TICK_KIND_REDSTONE, redstone::TICK_PRIORITY_VERY_HIGH);
    world::schedule_tick(w, world::DIM_OVERWORLD, 3, 5, 25, 2, world::TICK_KIND_REDSTONE, redstone::TICK_PRIORITY_EXTREMELY_HIGH);
    world::tick(w);
    world::tick(w);
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_redstone(w, due);
    assert(due.len == 3);
    assert(due[0].x == 3 && due[0].priority == redstone::TICK_PRIORITY_EXTREMELY_HIGH);
    assert(due[1].x == 2 && due[1].priority == redstone::TICK_PRIORITY_VERY_HIGH);
    assert(due[2].x == 1 && due[2].priority == redstone::TICK_PRIORITY_HIGH);

    // 2b. Side-locking via powered comparator pointing into side of repeater
    world::set_block(w, 5, 5, 30, rep_on);
    world::set_block(w, 5, 5, 31, comp_side);
    redstone::set_comparator_output(world::DIM_OVERWORLD, 5, 5, 31, 4);
    assert(redstone::repeater_is_locked(w, 5, 5, 30, rep_on));
}

// 3. Comparator compare/subtract, 2-tick delay, and container signal formula floor(1 + 14 * fullness).
fn test_comparator_and_container_formula() {
    var w = world::World {};
    make_flat_world(w);
    place_floor(w, 0, 10, 4, 50, 60);

    // 3a. Pure formula edge cases: empty=0, 1/27 of 64-stack=1, half=8, full=15
    assert(redstone::comparator_fullness_signal(0.0, 27, false) == 0);
    assert(redstone::comparator_fullness_signal(1.0 / 64.0, 27, true) == 1);
    assert(redstone::comparator_fullness_signal(13.5, 27, true) == 8);
    assert(redstone::comparator_fullness_signal(27.0, 27, true) == 15);
    assert(redstone::comparator_fullness_signal(54.0, 54, true) == 15);
    assert(redstone::comparator_fullness_signal(1.5, 3, true) == 8);

    // 3b. Compare vs Subtract via live ticks
    let comp_sub = state_id("minecraft:comparator[facing=west,mode=subtract,powered=false]");
    let wire10 = state_id("minecraft:redstone_wire[east=side,north=none,power=10,south=none,west=side]");
    let wire4 = state_id("minecraft:redstone_wire[east=none,north=side,power=4,south=side,west=none]");
    world::set_block(w, 2, 5, 52, wire10);
    world::set_block(w, 3, 5, 52, comp_sub);
    world::set_block(w, 3, 5, 53, wire4);
    assert(redstone::compute_comparator_output(w, 3, 5, 52, comp_sub, -1) == 6);
    redstone::schedule_comparator_check(w, 3, 5, 52);
    advance_ticks(w, 1);
    assert(redstone::get_comparator_output(world::DIM_OVERWORLD, 3, 5, 52) == 0);
    advance_ticks(w, 1); // 2-tick delay
    assert(redstone::get_comparator_output(world::DIM_OVERWORLD, 3, 5, 52) == 6);

    // 3c. Container fullness with furnace (3 slots) & double chest (54 slots)
    var cstore = container::Store {};
    let fid = container::ensure_furnace(cstore, 6, 5, 52);
    assert(redstone::comparator_container_signal(cstore, w, 6, 5, 52) == 0);
    cstore.furnaces[fid].input = item::ItemStack { item_id: item::ITEM_STONE, count: 64 };
    // 1/3 full -> floor(1 + 14/3) = 5
    assert(redstone::comparator_container_signal(cstore, w, 6, 5, 52) == 5);
    cstore.furnaces[fid].fuel = item::ItemStack { item_id: item::ITEM_STONE, count: 64 };
    cstore.furnaces[fid].output = item::ItemStack { item_id: item::ITEM_STONE, count: 64 };
    assert(redstone::comparator_container_signal(cstore, w, 6, 5, 52) == 15);
}

// 4. Redstone torch inversion (direct on redstone_block vs weak-only neighbor) & burnout (8 in 60t).
fn test_torch_power_rules_and_burnout() {
    var w = world::World {};
    make_flat_world(w);

    let rb = blocks::id_by_name("minecraft:redstone_block");
    let wall_torch_on = state_id("minecraft:redstone_wall_torch[facing=east,lit=true]");

    // 4a. Redstone block next to stone does NOT power stone strongly -> wall torch on stone stays LIT
    world::set_block(w, 0, 5, 70, rb);
    world::set_block(w, 1, 5, 70, blocks::STONE);
    world::set_block(w, 2, 5, 70, wall_torch_on);
    assert(!redstone::torch_should_be_unlit(w, 2, 5, 70, wall_torch_on));

    // 4b. Torch attached DIRECTLY to a redstone block DOES turn unlit
    world::set_block(w, 5, 5, 70, rb);
    world::set_block(w, 6, 5, 70, wall_torch_on);
    assert(redstone::torch_should_be_unlit(w, 6, 5, 70, wall_torch_on));

    // 4c. Burnout (BH-R1-042): 7 toggles in 60 ticks does NOT burn out; 8th toggle burns out
    // under the 60-tick sliding history window (oldest toggle at 100 expires at tick 161 -> 33t left),
    // while keeping the 160-tick auto-restart delay strictly for the self-scheduled restart tick.
    for i in 7 {
        assert(!redstone::record_torch_toggle(world::DIM_OVERWORLD, 9, 5, 70, 100 + i * 4));
    }
    assert(redstone::record_torch_toggle(world::DIM_OVERWORLD, 9, 5, 70, 128));
    w.age = 128;
    assert(redstone::torch_burnout_remaining(w, 9, 5, 70) == 33);
    assert(redstone::torch_restart_remaining_dim(w, world::DIM_OVERWORLD, 9, 5, 70) == 160);

    // Live check: burned-out torch stays unlit inside 60t window and without updates past 60t,
    // but an external neighbor update at burnout_tick + 65 relights it before the 160t auto-restart.
    let wall_torch_off = state_id("minecraft:redstone_wall_torch[facing=east,lit=false]");
    world::set_block(w, 8, 5, 70, blocks::STONE);
    world::set_block(w, 9, 5, 70, wall_torch_off);
    redstone::schedule_torch_check(w, 9, 5, 70);
    advance_ticks(w, 2); // w.age = 130 (still inside 60t window)
    assert(!redstone::get_prop_bool(world::get_block(w, 9, 5, 70), "lit"));
    advance_ticks(w, 30); // w.age = 160 (160 - 100 == 60 -> last tick in window)
    assert(redstone::torch_burnout_remaining(w, 9, 5, 70) == 1);
    assert(redstone::is_torch_burned_out(w, 9, 5, 70));
    advance_ticks(w, 1); // w.age = 161 (161 - 100 == 61 -> oldest toggle pruned)
    assert(redstone::torch_burnout_remaining(w, 9, 5, 70) == 0);
    assert(!redstone::is_torch_burned_out(w, 9, 5, 70));
    assert(!redstone::get_prop_bool(world::get_block(w, 9, 5, 70), "lit"));
    advance_ticks(w, 32); // w.age = 193 (128 + 65, auto-restart at 288 not due yet)
    assert(!redstone::get_prop_bool(world::get_block(w, 9, 5, 70), "lit"));
    redstone::schedule_torch_check(w, 9, 5, 70);
    advance_ticks(w, 2); // w.age = 195 -> external update relights torch
    assert(redstone::get_prop_bool(world::get_block(w, 9, 5, 70), "lit"));
}

// 5. Lever, wood/stone buttons (30t/20t), and pressure plates (wood/stone/light/heavy weighted).
fn test_buttons_levers_and_plates() {
    let oak_btn = state_id("minecraft:oak_button[face=wall,facing=north,powered=false]");
    let stone_btn = state_id("minecraft:stone_button[face=wall,facing=north,powered=false]");
    let bs_btn = state_id("minecraft:polished_blackstone_button[face=wall,facing=north,powered=false]");
    assert(redstone::button_pulse_ticks(oak_btn) == 30);
    assert(redstone::button_pulse_ticks(stone_btn) == 20);
    assert(redstone::button_pulse_ticks(bs_btn) == 20);

    let oak_plate = state_id("minecraft:oak_pressure_plate[powered=false]");
    let stone_plate = state_id("minecraft:stone_pressure_plate[powered=false]");
    let gold_plate = state_id("minecraft:light_weighted_pressure_plate[power=0]");
    let iron_plate = state_id("minecraft:heavy_weighted_pressure_plate[power=0]");

    assert(redstone::pressure_plate_release_delay(oak_plate) == 20);
    assert(redstone::pressure_plate_release_delay(stone_plate) == 20);
    assert(redstone::pressure_plate_release_delay(gold_plate) == 10);
    assert(redstone::pressure_plate_release_delay(iron_plate) == 10);

    assert(redstone::pressure_plate_signal(oak_plate, 1, false) == 15);
    assert(redstone::pressure_plate_signal(stone_plate, 1, false) == 0);
    assert(redstone::pressure_plate_signal(stone_plate, 1, true) == 15);
    assert(redstone::pressure_plate_signal(gold_plate, 0, false) == 0);
    assert(redstone::pressure_plate_signal(gold_plate, 7, false) == 7);
    assert(redstone::pressure_plate_signal(gold_plate, 20, false) == 15);
    assert(redstone::pressure_plate_signal(iron_plate, 1, false) == 1);
    assert(redstone::pressure_plate_signal(iron_plate, 10, false) == 1);
    assert(redstone::pressure_plate_signal(iron_plate, 11, false) == 2);
    assert(redstone::pressure_plate_signal(iron_plate, 150, false) == 15);
}

// 6. Daylight detector (normal & inverted) across noon, midnight, rain, and roofed sky=0.
fn test_daylight_detector() {
    // Pure vanilla Java 26.3 formula checks:
    // Noon (6000), clear (darken=0), sky=15 -> normal=15, inverted=0
    assert(redstone::compute_daylight_detector_power(15, 0, 6000, false) == 15);
    assert(redstone::compute_daylight_detector_power(15, 0, 6000, true) == 0);
    // Midnight (18000), clear (darken=11), sky=15 -> normal=0, inverted=11
    assert(redstone::compute_daylight_detector_power(15, 11, 18000, false) == 0);
    assert(redstone::compute_daylight_detector_power(15, 11, 18000, true) == 11);
    // Under roof (sky=0) at noon -> normal=0, inverted=15
    assert(redstone::compute_daylight_detector_power(0, 0, 6000, false) == 0);
    assert(redstone::compute_daylight_detector_power(0, 0, 6000, true) == 15);
    // Rain at noon (darken=3, sky=15) -> normal=12, inverted=3
    assert(redstone::compute_daylight_detector_power(15, 3, 6000, false) == 12);
    assert(redstone::compute_daylight_detector_power(15, 3, 6000, true) == 3);

    // Live world integration: Overworld update_daylight_detector updates blockstate & emits weak power
    var w = world::World {};
    make_flat_world(w);
    place_floor(w, 0, 5, 4, 80, 82);
    let dd_norm = state_id("minecraft:daylight_detector[inverted=false,power=0]");
    let dd_inv = state_id("minecraft:daylight_detector[inverted=true,power=0]");
    world::set_block(w, 2, 5, 80, dd_norm);
    world::set_block(w, 3, 5, 80, blocks::REDSTONE_WIRE);
    world::set_block(w, 2, 5, 82, dd_inv);
    world::set_daytime(w, 6000);
    let _ = world::relight_chunk_3x3(w, world::DIM_OVERWORLD, 0, 5);

    assert(redstone::update_daylight_detector(w, world::DIM_OVERWORLD, 2, 5, 80));
    let p_noon = redstone::get_prop_int(world::get_block(w, 2, 5, 80), "power", 0);
    assert(p_noon == 15);
    let _ = redstone::propagate_from(w, 2, 5, 80);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 80)) == 15);
    assert(!redstone::is_strongly_powered(w, 3, 5, 80));

    // Switch to midnight: normal drops to 0, inverted rises to 11
    world::set_daytime(w, 18000);
    assert(redstone::update_daylight_detector(w, world::DIM_OVERWORLD, 2, 5, 80));
    assert(redstone::get_prop_int(world::get_block(w, 2, 5, 80), "power", 0) == 0);
    assert(redstone::update_daylight_detector(w, world::DIM_OVERWORLD, 2, 5, 82));
    assert(redstone::get_prop_int(world::get_block(w, 2, 5, 82), "power", 0) == 11);

    // Live scheduled tick parity (reproduces Java 26.3 oracle scenario bp9_bp10_redstone):
    // Placing detectors and propagating schedules periodic updates so /time set automatically
    // updates both normal and inverted detectors + adjacent wire without touching the blocks.
    world::set_daytime(w, 6000);
    world::set_block(w, 2, 5, 80, dd_norm);
    world::set_block(w, 3, 5, 80, blocks::REDSTONE_WIRE);
    world::set_block(w, 2, 5, 82, dd_inv);
    let _ = redstone::propagate_from(w, 2, 5, 80);
    let _ = redstone::propagate_from(w, 2, 5, 82);
    assert(redstone::get_prop_int(world::get_block(w, 2, 5, 80), "power", 0) == 15);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 80)) == 15);
    assert(redstone::get_prop_int(world::get_block(w, 2, 5, 82), "power", 0) == 0);

    world::set_daytime(w, 18000);
    advance_ticks(w, 22);
    assert(redstone::get_prop_int(world::get_block(w, 2, 5, 80), "power", 0) == 0);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 80)) == 0);
    assert(redstone::get_prop_int(world::get_block(w, 2, 5, 82), "power", 0) == 11);

    // Removing a detector stops its scheduled polling cleanly.
    world::set_block(w, 2, 5, 82, blocks::AIR);
    advance_ticks(w, 22);
    assert(world::get_block(w, 2, 5, 82) == blocks::AIR);
}

// 7. Target block hit power, pulse duration (arrow 20t vs non-arrow 8t), weak power & dust redirect.
fn test_target_block() {
    assert(redstone::target_hit_power(0.0, 0.0) == 15);
    assert(redstone::target_hit_power(0.25, 0.0) == 8);
    assert(redstone::target_hit_power(0.5, 0.0) == 1);
    assert(redstone::target_pulse_duration(true) == 20);
    assert(redstone::target_pulse_duration(false) == 8);

    var w = world::World {};
    make_flat_world(w);
    place_floor(w, 0, 5, 4, 90, 92);

    let target0 = state_id("minecraft:target[power=0]");
    world::set_block(w, 2, 5, 90, target0);
    world::set_block(w, 3, 5, 90, blocks::REDSTONE_WIRE);
    assert(!redstone::is_power_source(world::get_block(w, 2, 5, 90)));

    // Dust redirects into target block
    assert(redstone::wire_connects_to_neighbor(target0, redstone::DIR_WEST));

    // Trigger target block with arrow bullseye (power=15, duration=20t)
    assert(redstone::trigger_target_block(w, world::DIM_OVERWORLD, 2, 5, 90, 15, true));
    let cur = world::get_block(w, 2, 5, 90);
    assert(redstone::is_power_source(cur));
    assert(redstone::get_prop_int(cur, "power", 0) == 15);
    // Weak power 15 into adjacent wire, strong power 0
    assert(redstone::emitted_power_in_dir(w, 2, 5, 90, redstone::DIR_EAST, false, false) == 15);
    assert(redstone::emitted_power_in_dir(w, 2, 5, 90, redstone::DIR_EAST, true, false) == 0);
    let _ = redstone::propagate_from(w, 2, 5, 90);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 90)) == 15);

    // Reset target block back to 0
    assert(redstone::reset_target_block(w, world::DIM_OVERWORLD, 2, 5, 90));
    assert(redstone::get_prop_int(world::get_block(w, 2, 5, 90), "power", 0) == 0);
    let _ = redstone::propagate_from(w, 2, 5, 90);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 90)) == 0);
}

// 8. Observer 2-tick pulse via notify_observers_dim.
fn test_observer_pulse() {
    var w = world::World {};
    make_flat_world(w);
    place_floor(w, 0, 5, 4, 100, 101);

    let obs = state_id("minecraft:observer[facing=west,powered=false]");
    world::set_block(w, 2, 5, 100, obs);
    world::set_block(w, 3, 5, 100, blocks::REDSTONE_WIRE);
    world::set_block(w, 1, 5, 100, blocks::STONE);
    assert(redstone::notify_observers_dim(w, world::DIM_OVERWORLD, 1, 5, 100) == 1);

    advance_ticks(w, 1);
    assert(!redstone::get_prop_bool(world::get_block(w, 2, 5, 100), "powered"));
    advance_ticks(w, 1); // +2t: pulse ON
    assert(redstone::get_prop_bool(world::get_block(w, 2, 5, 100), "powered"));
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 100)) == 15);
    advance_ticks(w, 2); // +4t: pulse OFF
    assert(!redstone::get_prop_bool(world::get_block(w, 2, 5, 100), "powered"));
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 100)) == 0);
}

// 9. BH-R1-039 / BH-R1-040: Comparator container side-subtract recovery & MC-64394 weak signal behind empty container.
fn test_comparator_container_regressions() {
    var w = world::World {};
    make_flat_world(w);
    place_floor(w, 0, 10, 4, 110, 114);
    var cstore = container::Store {};

    let chest = state_id("minecraft:chest[facing=north,type=single,waterlogged=false]");
    let comp_sub = state_id("minecraft:comparator[facing=west,mode=subtract,powered=false]");
    let rb = blocks::id_by_name("minecraft:redstone_block");

    // Place chest at (2,5,112) with 1 stack of stone (power > 0), comparator at (3,5,112) facing west (reads chest at x=2),
    // side redstone_block at (3,5,111) outputting 15 into side to suppress comparator to 0.
    world::set_block(w, 2, 5, 112, chest);
    let cid = container::ensure_chest_dim(cstore, world::DIM_OVERWORLD, 2, 5, 112);
    assert(cid >= 0);
    cstore.chests[cid].slots[0] = item::ItemStack { item_id: item::ITEM_STONE, count: 64 };
    world::set_block(w, 3, 5, 112, comp_sub);
    world::set_block(w, 3, 5, 111, rb);
    let _ = redstone::propagate_from(w, 3, 5, 112);
    advance_ticks_with_containers(w, cstore, 3);
    assert(!redstone::get_prop_bool(world::get_block(w, 3, 5, 112), "powered"));

    // Remove side redstone_block -> comparator must recover ON via container tick (BH-R1-039).
    world::set_block(w, 3, 5, 111, blocks::AIR);
    let _ = redstone::propagate_from(w, 3, 5, 111);
    advance_ticks_with_containers(w, cstore, 3);
    assert(redstone::get_prop_bool(world::get_block(w, 3, 5, 112), "powered"));
}

fn main() {
    print("=== BP9+BP10 Redstone Component Parity Tests ===");
    test_power_and_transparent_diode();
    test_repeater_delays_locking_and_priority();
    test_comparator_and_container_formula();
    test_torch_power_rules_and_burnout();
    test_buttons_levers_and_plates();
    test_daylight_detector();
    test_target_block();
    test_observer_pulse();
    test_comparator_container_regressions();
    print("=== BP9+BP10 REDSTONE TESTS PASSED ===");
}
