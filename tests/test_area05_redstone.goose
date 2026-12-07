// Area 05 deterministic tests: Java 26.3 redstone wire 0..15 & directional connections,
// strong vs weak power through opaque blocks, dust redirection, torch inversion (2t) & burnout
// (8 toggles / 60 ticks), repeater delays (2/4/6/8t) & locking, comparator compare/subtract &
// container fullness reading (0..15), observer 2-tick pulse, piston/sticky piston 12-block push
// limit & immovable blocks, buttons (20t/30t), levers, pressure plates, doors/trapdoors/gates,
// redstone lamps, and TNT ignition.

import std;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.container;
import lw.gameplay.crafting;
import lw.world.world;
import lw.world.redstone;

fn make_flat_world(w: world::World&) {
    var cfg = config::WorldConfig {};
    cfg.world_type = "superflat";
    cfg.persistence = false;
    world::init(w, cfg, 50505);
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

fn place_support_floor(w: world::World&, x0: i32, x1: i32, y: i32, z0: i32, z1: i32) {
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

// 1. Redstone wire: 0..15 decay, multi-source recompute, directional connections (step up/down & cut),
//    strong vs weak power through opaque blocks, and dust redirection.
fn test_wire_power_connections_strong_weak_and_redirection() {
    var w = world::World {};
    make_flat_world(w);
    place_support_floor(w, 0, 21, 4, 0, 26);

    // 1a. Signal decay 15 -> 1 -> 0 across 16 wire blocks
    let rb = blocks::id_by_name("minecraft:redstone_block");
    assert(rb != blocks::AIR);
    world::set_block(w, 0, 5, 0, rb);
    for i in 1..17 {
        world::set_block(w, i as i32, 5, 0, blocks::REDSTONE_WIRE);
    }
    let _ = redstone::propagate_from(w, 0, 5, 0);
    for i in 1..16 {
        let p = redstone::wire_power_of(world::get_block(w, i as i32, 5, 0));
        assert(p == (16 - i) as u8);
    }
    assert(redstone::wire_power_of(world::get_block(w, 16, 5, 0)) == 0);

    // Multi-source recompute: second source at x=16 keeps line powered when x=0 is removed
    world::set_block(w, 17, 5, 0, rb);
    let _ = redstone::propagate_from(w, 17, 5, 0);
    assert(redstone::wire_power_of(world::get_block(w, 16, 5, 0)) == 15);
    world::set_block(w, 0, 5, 0, blocks::AIR);
    let _ = redstone::propagate_from(w, 0, 5, 0);
    assert(redstone::wire_power_of(world::get_block(w, 16, 5, 0)) == 15);
    assert(redstone::wire_power_of(world::get_block(w, 2, 5, 0)) == 1);
    assert(redstone::wire_power_of(world::get_block(w, 1, 5, 0)) == 0);

    // 1b. Directional connections: step up 1 block (east=up) and step down 1 block (side)
    world::set_block(w, 0, 5, 10, rb);
    world::set_block(w, 1, 5, 10, blocks::REDSTONE_WIRE);
    world::set_block(w, 2, 5, 10, blocks::STONE);
    world::set_block(w, 2, 6, 10, blocks::REDSTONE_WIRE);
    world::set_block(w, 3, 5, 10, blocks::REDSTONE_WIRE);
    let _ = redstone::propagate_from(w, 0, 5, 10);
    assert(redstone::wire_side_prop(world::get_block(w, 1, 5, 10), redstone::DIR_EAST) == redstone::WIRE_UP);
    assert(redstone::wire_power_of(world::get_block(w, 1, 5, 10)) == 15);
    assert(redstone::wire_power_of(world::get_block(w, 2, 6, 10)) == 14);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 10)) == 13);

    // Opaque block above lower wire cuts step-up signal
    world::set_block(w, 1, 6, 10, blocks::STONE);
    let _ = redstone::propagate_from(w, 1, 5, 10);
    assert(redstone::wire_power_of(world::get_block(w, 2, 6, 10)) == 0);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 10)) == 0);

    // 1c. Strong vs Weak power through opaque blocks
    // Strong: powered repeater (facing=west -> outputs east) -> STONE -> wire gets 15
    let rep_on = state_id("minecraft:repeater[delay=1,facing=west,locked=false,powered=true]");
    world::set_block(w, 0, 5, 20, rep_on);
    world::set_block(w, 1, 5, 20, blocks::STONE);
    world::set_block(w, 2, 5, 20, blocks::REDSTONE_WIRE);
    let _ = redstone::propagate_from(w, 0, 5, 20);
    assert(redstone::is_strongly_powered(w, 1, 5, 20));
    assert(redstone::wire_power_of(world::get_block(w, 2, 5, 20)) == 15);

    // Transparent block (glass) does NOT conduct strong power
    world::set_block(w, 1, 5, 20, blocks::GLASS);
    let _ = redstone::propagate_from(w, 0, 5, 20);
    assert(redstone::wire_power_of(world::get_block(w, 2, 5, 20)) == 0);

    // Weak: wire -> STONE -> wire does NOT power second wire, but DOES power adjacent lamp
    world::set_block(w, 0, 5, 25, rb);
    world::set_block(w, 1, 5, 25, blocks::REDSTONE_WIRE);
    world::set_block(w, 2, 5, 25, blocks::STONE);
    world::set_block(w, 3, 5, 25, blocks::REDSTONE_WIRE);
    world::set_block(w, 2, 5, 26, blocks::REDSTONE_LAMP);
    let _ = redstone::propagate_from(w, 0, 5, 25);
    assert(!redstone::is_strongly_powered(w, 2, 5, 25));
    assert(redstone::is_weakly_powered(w, 2, 5, 25));
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 25)) == 0);
    assert(world::get_block(w, 2, 5, 26) == blocks::REDSTONE_LAMP_LIT);

    // 1d. Dust redirection: straight N-S dust does NOT power east lamp; removing redirect powers it
    world::set_block(w, 20, 5, 20, rb);
    world::set_block(w, 20, 5, 21, blocks::REDSTONE_WIRE);
    world::set_block(w, 20, 5, 22, blocks::REDSTONE_WIRE);
    world::set_block(w, 21, 5, 21, blocks::REDSTONE_LAMP);
    let _ = redstone::propagate_from(w, 20, 5, 20);
    // Wire at (20,5,21) connects north & south, so east=none -> east lamp stays OFF
    assert(redstone::wire_side_prop(world::get_block(w, 20, 5, 21), redstone::DIR_EAST) == redstone::WIRE_NONE);
    assert(world::get_block(w, 21, 5, 21) == blocks::REDSTONE_LAMP);

    // Remove south wire and place west source -> wire becomes E-W line pointing into east lamp!
    world::set_block(w, 20, 5, 20, blocks::AIR);
    world::set_block(w, 20, 5, 22, blocks::AIR);
    world::set_block(w, 19, 5, 21, rb);
    let _ = redstone::propagate_from(w, 19, 5, 21);
    assert(redstone::wire_side_prop(world::get_block(w, 20, 5, 21), redstone::DIR_EAST) == redstone::WIRE_SIDE);
    assert(world::get_block(w, 21, 5, 21) == blocks::REDSTONE_LAMP_LIT);
}

// 2. Redstone torches: inversion with 2-tick delay & burnout (8 toggles in 60 ticks).
fn test_torch_inversion_and_burnout() {
    var w = world::World {};
    make_flat_world(w);

    // 2a. Inversion with 2-tick delay (lever -> stone -> wall torch -> lamp)
    let lever_off = state_id("minecraft:lever[face=floor,facing=north,powered=false]");
    let wall_torch_on = state_id("minecraft:redstone_wall_torch[facing=east,lit=true]");
    world::set_block(w, 0, 5, 35, lever_off);
    world::set_block(w, 0, 4, 35, blocks::STONE);
    world::set_block(w, 1, 4, 35, wall_torch_on);
    world::set_block(w, 2, 4, 35, blocks::REDSTONE_LAMP);
    let _ = redstone::propagate_from(w, 1, 4, 35);
    assert(world::get_block(w, 2, 4, 35) == blocks::REDSTONE_LAMP_LIT);

    // Flip lever ON -> stone strongly powered -> torch schedules 2-tick turn-off
    assert(redstone::interact_block(w, 0, 5, 35));
    // Tick 1: torch still lit
    advance_ticks(w, 1);
    assert(redstone::get_prop_bool(world::get_block(w, 1, 4, 35), "lit"));
    // Tick 2: torch turns unlit and schedules 4-tick lamp turn-off
    advance_ticks(w, 1);
    assert(!redstone::get_prop_bool(world::get_block(w, 1, 4, 35), "lit"));
    assert(world::get_block(w, 2, 4, 35) == blocks::REDSTONE_LAMP_LIT);
    advance_ticks(w, 4);
    assert(world::get_block(w, 2, 4, 35) == blocks::REDSTONE_LAMP);

    // Flip lever OFF -> torch turns back ON after 2 ticks
    assert(redstone::interact_block(w, 0, 5, 35));
    advance_ticks(w, 1);
    assert(!redstone::get_prop_bool(world::get_block(w, 1, 4, 35), "lit"));
    advance_ticks(w, 1);
    assert(redstone::get_prop_bool(world::get_block(w, 1, 4, 35), "lit"));
    assert(world::get_block(w, 2, 4, 35) == blocks::REDSTONE_LAMP_LIT);

    // 2b. Burnout protection: 8 toggles within 60 ticks burns out the torch
    for _ in 7 {
        assert(redstone::interact_block(w, 0, 5, 35)); // ON -> torch off in 2t
        advance_ticks(w, 2);
        assert(!redstone::get_prop_bool(world::get_block(w, 1, 4, 35), "lit"));
        if redstone::is_torch_burned_out(w, 1, 4, 35) { break; }
        assert(redstone::interact_block(w, 0, 5, 35)); // OFF -> torch on in 2t
        advance_ticks(w, 2);
    }
    // 8th toggle triggers burnout
    assert(redstone::is_torch_burned_out(w, 1, 4, 35));
    // Unpowering attached block while burned out keeps torch OFF
    assert(redstone::interact_block(w, 0, 5, 35));
    advance_ticks(w, 4);
    assert(!redstone::get_prop_bool(world::get_block(w, 1, 4, 35), "lit"));
    // After 160-tick cooldown, torch recovers
    advance_ticks(w, 160);
    assert(!redstone::is_torch_burned_out(w, 1, 4, 35));
    assert(redstone::get_prop_bool(world::get_block(w, 1, 4, 35), "lit"));
}

// 3. Repeaters: 2/4/6/8 tick delays, directional I/O, and repeater locking.
fn test_repeater_delays_and_locking() {
    var w = world::World {};
    make_flat_world(w);
    place_support_floor(w, 0, 2, 4, 40, 62);

    let lever_off = state_id("minecraft:lever[face=floor,facing=north,powered=false]");

    // 3a. Test all 4 delay settings: delay=1..4 -> 2, 4, 6, 8 game ticks
    for d in 1..5 {
        let z: i32 = 40 + (d as i32) * 3;
        var rep_str: u8[>..] = [];
        format(rep_str, "minecraft:repeater[delay=", d, ",facing=west,locked=false,powered=false]");
        let rep = state_id(rep_str);
        world::set_block(w, 0, 5, z, lever_off);
        world::set_block(w, 1, 5, z, rep);
        world::set_block(w, 2, 5, z, blocks::REDSTONE_LAMP);

        assert(redstone::interact_block(w, 0, 5, z));
        let expected_ticks: i32 = (d as i32) * 2;
        advance_ticks(w, expected_ticks - 1);
        assert(!redstone::get_prop_bool(world::get_block(w, 1, 5, z), "powered"));
        assert(world::get_block(w, 2, 5, z) == blocks::REDSTONE_LAMP);
        advance_ticks(w, 1);
        assert(redstone::get_prop_bool(world::get_block(w, 1, 5, z), "powered"));
        assert(world::get_block(w, 2, 5, z) == blocks::REDSTONE_LAMP_LIT);
    }

    // 3b. Repeater locking from side repeater
    let rep_main = state_id("minecraft:repeater[delay=1,facing=west,locked=false,powered=false]");
    let rep_side = state_id("minecraft:repeater[delay=1,facing=south,locked=false,powered=false]");
    world::set_block(w, 0, 5, 60, lever_off); // back input
    world::set_block(w, 1, 5, 60, rep_main);
    world::set_block(w, 2, 5, 60, blocks::REDSTONE_LAMP);
    world::set_block(w, 1, 5, 61, rep_side);  // south side repeater pointing north into main
    world::set_block(w, 1, 5, 62, lever_off); // side lock lever

    // Turn main repeater ON
    assert(redstone::interact_block(w, 0, 5, 60));
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block(w, 1, 5, 60), "powered"));
    assert(world::get_block(w, 2, 5, 60) == blocks::REDSTONE_LAMP_LIT);

    // Activate side repeater to lock main repeater
    assert(redstone::interact_block(w, 1, 5, 62));
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block(w, 1, 5, 61), "powered"));
    assert(redstone::get_prop_bool(world::get_block(w, 1, 5, 60), "locked"));

    // Turn back input OFF while locked -> main repeater MUST remain powered!
    assert(redstone::interact_block(w, 0, 5, 60));
    advance_ticks(w, 6);
    assert(redstone::get_prop_bool(world::get_block(w, 1, 5, 60), "powered"));
    assert(world::get_block(w, 2, 5, 60) == blocks::REDSTONE_LAMP_LIT);

    // Unlock side repeater -> main repeater unlocks and turns OFF after 2 ticks, lamp after 4 more ticks
    assert(redstone::interact_block(w, 1, 5, 62));
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block(w, 1, 5, 60), "locked"));
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block(w, 1, 5, 60), "powered"));
    advance_ticks(w, 4);
    assert(world::get_block(w, 2, 5, 60) == blocks::REDSTONE_LAMP);
}

// 4. Comparators: compare mode, subtract mode, and container fullness reading (0..15).
fn test_comparator_compare_subtract_and_containers() {
    var w = world::World {};
    make_flat_world(w);
    place_support_floor(w, -4, 21, 4, 70, 75);

    let comp_cmp = state_id("minecraft:comparator[facing=west,mode=compare,powered=false]");
    let comp_sub = state_id("minecraft:comparator[facing=west,mode=subtract,powered=false]");

    // Rear input A = 12 (from real redstone_block at x=-4 -> wires at -3..0 giving 15,14,13,12)
    let rb = blocks::id_by_name("minecraft:redstone_block");
    world::set_block(w, -4, 5, 70, rb);
    world::set_block(w, -3, 5, 70, blocks::REDSTONE_WIRE);
    world::set_block(w, -2, 5, 70, blocks::REDSTONE_WIRE);
    world::set_block(w, -1, 5, 70, blocks::REDSTONE_WIRE);
    world::set_block(w, 0, 5, 70, blocks::REDSTONE_WIRE);
    let _ = redstone::propagate_from(w, -4, 5, 70);
    assert(redstone::wire_power_of(world::get_block(w, 0, 5, 70)) == 12);

    let wire5 = state_id("minecraft:redstone_wire[east=none,north=side,power=5,south=side,west=none]");
    let wire14 = state_id("minecraft:redstone_wire[east=none,north=side,power=14,south=side,west=none]");

    world::set_block(w, 1, 5, 70, comp_cmp);
    world::set_block(w, 1, 5, 71, wire5);
    world::set_block(w, 2, 5, 70, blocks::REDSTONE_WIRE);

    // Compare mode: A=12 >= B=5 -> output 12
    assert(redstone::compute_comparator_output(w, 1, 5, 70, comp_cmp, -1) == 12);
    redstone::schedule_comparator_check(w, 1, 5, 70);
    advance_ticks(w, 2);
    assert(redstone::get_comparator_output(world::DIM_OVERWORLD, 1, 5, 70) == 12);
    assert(redstone::wire_power_of(world::get_block(w, 2, 5, 70)) == 12);

    // Compare mode: A=12 < B=14 -> output 0
    world::set_block(w, 1, 5, 71, wire14);
    assert(redstone::compute_comparator_output(w, 1, 5, 70, comp_cmp, -1) == 0);

    // Subtract mode: A=12, B=5 -> 12 - 5 = 7
    world::set_block(w, 1, 5, 70, comp_sub);
    world::set_block(w, 1, 5, 71, wire5);
    assert(redstone::compute_comparator_output(w, 1, 5, 70, comp_sub, -1) == 7);
    redstone::schedule_comparator_check(w, 1, 5, 70);
    advance_ticks(w, 2);
    assert(redstone::get_comparator_output(world::DIM_OVERWORLD, 1, 5, 70) == 7);
    assert(redstone::wire_power_of(world::get_block(w, 2, 5, 70)) == 7);

    // Subtract mode clamp at 0: A=12, B=14 -> 0
    world::set_block(w, 1, 5, 71, wire14);
    assert(redstone::compute_comparator_output(w, 1, 5, 70, comp_sub, -1) == 0);

    // Container fullness reading (0..15) via container::Store
    var cstore = container::Store {};
    world::set_block(w, 10, 5, 70, blocks::CHEST);
    world::set_block(w, 11, 5, 70, comp_cmp);
    world::set_block(w, 12, 5, 70, blocks::REDSTONE_WIRE);
    let cid = container::ensure_chest(cstore, 10, 5, 70);

    // Empty chest -> 0
    assert(redstone::update_comparator_with_containers(w, cstore, 11, 5, 70) == 0);
    assert(redstone::wire_power_of(world::get_block(w, 12, 5, 70)) == 0);

    // 1 item in chest -> 1
    let _ = container::chest_insert_stack(cstore, cid, item::ItemStack { item_id: item::ITEM_STONE, count: 1 });
    assert(redstone::update_comparator_with_containers(w, cstore, 11, 5, 70) == 1);
    assert(redstone::wire_power_of(world::get_block(w, 12, 5, 70)) == 1);

    // Fill all 27 slots with 64 stone -> 15
    for s in 27 {
        cstore.chests[cid].slots[s] = item::ItemStack { item_id: item::ITEM_STONE, count: 64 };
    }
    assert(redstone::update_comparator_with_containers(w, cstore, 11, 5, 70) == 15);
    assert(redstone::wire_power_of(world::get_block(w, 12, 5, 70)) == 15);

    // Reading container through 1 opaque stone block
    world::set_block(w, 10, 5, 75, blocks::CHEST);
    world::set_block(w, 11, 5, 75, blocks::STONE);
    world::set_block(w, 12, 5, 75, comp_cmp);
    let cid2 = container::ensure_chest(cstore, 10, 5, 75);
    for s in 27 {
        cstore.chests[cid2].slots[s] = item::ItemStack { item_id: item::ITEM_STONE, count: 64 };
    }
    assert(redstone::update_comparator_with_containers(w, cstore, 12, 5, 75) == 15);

    // Blockstate container: composter level=5 -> 5
    let composter5 = state_id("minecraft:composter[level=5]");
    world::set_block(w, 20, 5, 70, composter5);
    world::set_block(w, 21, 5, 70, comp_cmp);
    assert(redstone::compute_comparator_output(w, 21, 5, 70, comp_cmp, -1) == 5);
}

// 5. Observers: 2-tick 15-power pulse on facing block state change.
fn test_observer_two_tick_pulse() {
    var w = world::World {};
    make_flat_world(w);
    place_support_floor(w, 4, 7, 4, 80, 81);

    // Observer at (5,5,80) facing west (watches (4,5,80)), outputs east to (6,5,80)
    let obs = state_id("minecraft:observer[facing=west,powered=false]");
    world::set_block(w, 5, 5, 80, obs);
    world::set_block(w, 6, 5, 80, blocks::REDSTONE_WIRE);
    world::set_block(w, 7, 5, 80, blocks::REDSTONE_LAMP);

    // Change block on non-facing side (5,5,81) -> observer must NOT trigger
    world::set_block(w, 5, 5, 81, blocks::STONE);
    assert(redstone::on_block_changed(w, 5, 5, 81) == 0);
    advance_ticks(w, 4);
    assert(!redstone::get_prop_bool(world::get_block(w, 5, 5, 80), "powered"));

    // Change watched block at (4,5,80) -> observer pulses ON at tick +2 for 2 ticks, OFF at tick +4
    world::set_block(w, 4, 5, 80, blocks::STONE);
    assert(redstone::on_block_changed(w, 4, 5, 80) == 1);
    advance_ticks(w, 1);
    assert(!redstone::get_prop_bool(world::get_block(w, 5, 5, 80), "powered"));
    advance_ticks(w, 1); // tick +2: pulse starts (power 15)
    assert(redstone::get_prop_bool(world::get_block(w, 5, 5, 80), "powered"));
    assert(redstone::wire_power_of(world::get_block(w, 6, 5, 80)) == 15);
    assert(world::get_block(w, 7, 5, 80) == blocks::REDSTONE_LAMP_LIT);
    advance_ticks(w, 1); // tick +3: still ON
    assert(redstone::get_prop_bool(world::get_block(w, 5, 5, 80), "powered"));
    advance_ticks(w, 1); // tick +4: pulse ends, lamp schedules 4-tick turn-off
    assert(!redstone::get_prop_bool(world::get_block(w, 5, 5, 80), "powered"));
    assert(redstone::wire_power_of(world::get_block(w, 6, 5, 80)) == 0);
    advance_ticks(w, 4);
    assert(world::get_block(w, 7, 5, 80) == blocks::REDSTONE_LAMP);
}

// 6. Pistons & sticky pistons: 12-block push limit, immovable blocks, sticky retraction.
fn test_pistons_push_limit_immovable_and_sticky() {
    var w = world::World {};
    make_flat_world(w);

    let piston_e = state_id("minecraft:piston[extended=false,facing=east]");
    let sticky_e = state_id("minecraft:sticky_piston[extended=false,facing=east]");
    let lever_off = state_id("minecraft:lever[face=floor,facing=north,powered=false]");

    // 6a. Exact 12-block push succeeds (with 2-tick B36 moving_piston transition)
    world::set_block(w, 0, 5, 90, lever_off);
    world::set_block(w, 1, 5, 90, piston_e);
    for i in 2..14 {
        world::set_block(w, i as i32, 5, 90, blocks::STONE);
    }
    assert(redstone::interact_block(w, 0, 5, 90));
    assert(redstone::get_prop_bool(world::get_block(w, 1, 5, 90), "extended"));
    assert(redstone::is_moving_piston(world::get_block(w, 2, 5, 90)));
    assert(redstone::is_moving_piston(world::get_block(w, 14, 5, 90)));
    advance_ticks(w, 2);
    assert(redstone::is_piston_head(world::get_block(w, 2, 5, 90)));
    assert(world::get_block(w, 14, 5, 90) == blocks::STONE);

    // Normal piston retraction leaves pushed block behind
    assert(redstone::interact_block(w, 0, 5, 90));
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block(w, 1, 5, 90), "extended"));
    assert(world::get_block(w, 2, 5, 90) == blocks::AIR);
    assert(world::get_block(w, 3, 5, 90) == blocks::STONE);

    // 6b. 13-block push fails (exceeds 12-block limit)
    world::set_block(w, 0, 5, 94, lever_off);
    world::set_block(w, 1, 5, 94, piston_e);
    for i in 2..15 {
        world::set_block(w, i as i32, 5, 94, blocks::STONE);
    }
    assert(redstone::interact_block(w, 0, 5, 94));
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block(w, 1, 5, 94), "extended"));
    assert(world::get_block(w, 15, 5, 94) == blocks::AIR);

    // 6c. Immovable blocks: bedrock, obsidian, crying_obsidian, extended piston
    let crying_obs = blocks::id_by_name("minecraft:crying_obsidian");
    let ext_piston = state_id("minecraft:piston[extended=true,facing=north]");
    let immovables: u16[4] = [blocks::BEDROCK, blocks::OBSIDIAN, crying_obs, ext_piston];
    for idx in 4 {
        let z: i32 = 98 + (idx as i32) * 2;
        world::set_block(w, 0, 5, z, lever_off);
        world::set_block(w, 1, 5, z, piston_e);
        world::set_block(w, 2, 5, z, immovables[idx]);
        assert(redstone::interact_block(w, 0, 5, z));
        advance_ticks(w, 2);
        assert(!redstone::get_prop_bool(world::get_block(w, 1, 5, z), "extended"));
        assert(world::get_block(w, 2, 5, z) == immovables[idx]);
    }

    // 6d. Sticky piston extends and pulls 1 movable block back on retraction
    world::set_block(w, 0, 5, 110, lever_off);
    world::set_block(w, 1, 5, 110, sticky_e);
    world::set_block(w, 2, 5, 110, blocks::OAK_PLANKS);
    assert(redstone::interact_block(w, 0, 5, 110));
    assert(redstone::get_prop_bool(world::get_block(w, 1, 5, 110), "extended"));
    advance_ticks(w, 2);
    assert(world::get_block(w, 3, 5, 110) == blocks::OAK_PLANKS);

    assert(redstone::interact_block(w, 0, 5, 110));
    assert(!redstone::get_prop_bool(world::get_block(w, 1, 5, 110), "extended"));
    assert(redstone::is_moving_piston(world::get_block(w, 2, 5, 110)));
    advance_ticks(w, 2);
    assert(world::get_block(w, 2, 5, 110) == blocks::OAK_PLANKS);
    assert(world::get_block(w, 3, 5, 110) == blocks::AIR);
}

// 7. Buttons (wood 30t, stone 20t), levers, pressure plates, doors/trapdoors/gates, lamps, TNT.
fn test_buttons_plates_doors_lamps_and_tnt() {
    var w = world::World {};
    make_flat_world(w);

    // 7a. Wood button = 30 ticks, Stone button = 20 ticks
    let wood_btn = state_id("minecraft:oak_button[face=wall,facing=north,powered=false]");
    let stone_btn = state_id("minecraft:stone_button[face=wall,facing=north,powered=false]");
    world::set_block(w, 0, 5, 120, wood_btn);
    world::set_block(w, 1, 5, 120, blocks::REDSTONE_LAMP);
    world::set_block(w, 5, 5, 120, stone_btn);
    world::set_block(w, 6, 5, 120, blocks::REDSTONE_LAMP);

    assert(redstone::interact_block(w, 0, 5, 120));
    assert(redstone::interact_block(w, 5, 5, 120));
    assert(world::get_block(w, 1, 5, 120) == blocks::REDSTONE_LAMP_LIT);
    assert(world::get_block(w, 6, 5, 120) == blocks::REDSTONE_LAMP_LIT);

    advance_ticks(w, 20);
    // Stone button released at tick 20 (lamp turns off 4 ticks later); wood button still active until tick 30
    assert(!redstone::get_prop_bool(world::get_block(w, 5, 5, 120), "powered"));
    assert(world::get_block(w, 6, 5, 120) == blocks::REDSTONE_LAMP_LIT);
    assert(redstone::get_prop_bool(world::get_block(w, 0, 5, 120), "powered"));
    assert(world::get_block(w, 1, 5, 120) == blocks::REDSTONE_LAMP_LIT);

    advance_ticks(w, 4); // tick 24: stone button's lamp finishes 4-tick turn-off
    assert(world::get_block(w, 6, 5, 120) == blocks::REDSTONE_LAMP);
    assert(redstone::get_prop_bool(world::get_block(w, 0, 5, 120), "powered"));
    assert(world::get_block(w, 1, 5, 120) == blocks::REDSTONE_LAMP_LIT);

    advance_ticks(w, 5); // tick 29
    assert(redstone::get_prop_bool(world::get_block(w, 0, 5, 120), "powered"));
    advance_ticks(w, 1); // tick 30
    assert(!redstone::get_prop_bool(world::get_block(w, 0, 5, 120), "powered"));
    assert(world::get_block(w, 1, 5, 120) == blocks::REDSTONE_LAMP_LIT);
    advance_ticks(w, 4); // tick 34: wood button's lamp finishes 4-tick turn-off
    assert(world::get_block(w, 1, 5, 120) == blocks::REDSTONE_LAMP);

    // 7b. Pressure plates: stone (mob/player only), wood (any entity), gold (light), iron (heavy)
    let stone_plate = state_id("minecraft:stone_pressure_plate[powered=false]");
    let oak_plate = state_id("minecraft:oak_pressure_plate[powered=false]");
    let gold_plate = state_id("minecraft:light_weighted_pressure_plate[power=0]");
    let iron_plate = state_id("minecraft:heavy_weighted_pressure_plate[power=0]");

    world::set_block(w, 0, 5, 126, stone_plate);
    world::set_block(w, 1, 5, 126, oak_plate);
    world::set_block(w, 2, 5, 126, gold_plate);
    world::set_block(w, 3, 5, 126, iron_plate);

    // Dropped item (is_mob_or_player=false) does NOT trigger stone plate, DOES trigger oak plate
    assert(!redstone::step_pressure_plate(w, 0, 5, 126, 1, false));
    assert(!redstone::get_prop_bool(world::get_block(w, 0, 5, 126), "powered"));
    assert(redstone::step_pressure_plate(w, 0, 5, 126, 1, true));
    assert(redstone::get_prop_bool(world::get_block(w, 0, 5, 126), "powered"));
    assert(redstone::step_pressure_plate(w, 1, 5, 126, 1, false));
    assert(redstone::get_prop_bool(world::get_block(w, 1, 5, 126), "powered"));

    // Gold plate: 5 entities -> power 5; Iron plate: 25 entities -> ceil(25/10) = 3
    assert(redstone::step_pressure_plate(w, 2, 5, 126, 5, false));
    assert(redstone::get_prop_int(world::get_block(w, 2, 5, 126), "power", 0) == 5);
    assert(redstone::step_pressure_plate(w, 3, 5, 126, 25, false));
    assert(redstone::get_prop_int(world::get_block(w, 3, 5, 126), "power", 0) == 3);

    // 7c. Iron door (both halves sync via redstone, hand click rejected), iron trapdoor, fence gate, TNT
    let lever_off = state_id("minecraft:lever[face=floor,facing=north,powered=false]");
    let iron_door_lo = state_id("minecraft:iron_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let iron_door_hi = state_id("minecraft:iron_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    let iron_td = state_id("minecraft:iron_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    let gate = state_id("minecraft:oak_fence_gate[facing=north,in_wall=false,open=false,powered=false]");

    world::set_block(w, 10, 5, 126, lever_off);
    world::set_block(w, 11, 5, 126, iron_door_lo);
    world::set_block(w, 11, 6, 126, iron_door_hi);
    world::set_block(w, 10, 5, 127, iron_td);
    world::set_block(w, 9, 5, 126, gate);

    // Hand-clicking iron door or iron trapdoor fails
    assert(!redstone::interact_block(w, 11, 5, 126));
    assert(!redstone::interact_block(w, 10, 5, 127));

    // Flipping lever opens both halves of iron door, iron trapdoor, and fence gate
    assert(redstone::interact_block(w, 10, 5, 126));
    assert(redstone::get_prop_bool(world::get_block(w, 11, 5, 126), "open"));
    assert(redstone::get_prop_bool(world::get_block(w, 11, 6, 126), "open"));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 5, 127), "open"));
    assert(redstone::get_prop_bool(world::get_block(w, 9, 5, 126), "open"));

    // TNT ignition signal via propagate_collect
    world::set_block(w, 20, 5, 126, blocks::REDSTONE_TORCH);
    world::set_block(w, 21, 5, 126, blocks::TNT);
    var chg: redstone::ChangedBlock[>..] = [];
    var tnt: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_collect(w, 20, 5, 126, chg, tnt);
    assert(tnt.len == 1 && tnt[0].x == 21 && tnt[0].y == 5 && tnt[0].z == 126);
}

// 8. Piston facing partial/full state ID resolution (Vanilla 26.3 parity) & redstone block push.
fn test_piston_facing_state_ids() {
    // Vanilla 26.3 minecraft:piston states:
    //   2373..2378: extended=true  (north, east, south, west, up, down)
    //   2379..2384: extended=false (north=default, east, south, west, up, down)
    assert(blocks::id_by_name("minecraft:piston") == 2379);
    assert(blocks::id_by_name("minecraft:piston[facing=north]") == 2379);
    assert(blocks::id_by_name("minecraft:piston[facing=east]") == 2380);
    assert(blocks::id_by_name("minecraft:piston[facing=south]") == 2381);
    assert(blocks::id_by_name("minecraft:piston[facing=west]") == 2382);
    assert(blocks::id_by_name("minecraft:piston[facing=up]") == 2383);
    assert(blocks::id_by_name("minecraft:piston[facing=down]") == 2384);
    assert(blocks::id_by_name("minecraft:piston[extended=false,facing=east]") == 2380);
    assert(blocks::id_by_name("minecraft:piston[extended=true,facing=east]") == 2374);
    assert(blocks::id_by_state_str("minecraft:piston[facing=east]") == 2380);
    assert(blocks::id_by_state_str("minecraft:piston[extended=true,facing=east]") == 2374);

    // Placing piston[facing=east] powered by adjacent redstone_block extends to 2374 (extended=true,facing=east)
    var w = world::World {};
    make_flat_world(w);
    let p_east = blocks::id_by_name("minecraft:piston[facing=east]");
    let rb = blocks::id_by_name("minecraft:redstone_block");
    world::set_block(w, 12, 64, 2, p_east);
    world::set_block(w, 13, 64, 2, blocks::STONE);
    world::set_block(w, 14, 64, 2, blocks::STONE);
    world::set_block(w, 11, 64, 2, rb);
    let _ = redstone::propagate_from(w, 11, 64, 2);
    assert(world::get_block(w, 12, 64, 2) == 2374);
    assert(redstone::is_moving_piston(world::get_block(w, 13, 64, 2)));
    advance_ticks(w, 2);
    assert(redstone::is_piston_head(world::get_block(w, 13, 64, 2)));
    assert(world::get_block(w, 14, 64, 2) == blocks::STONE);
    assert(world::get_block(w, 15, 64, 2) == blocks::STONE);
}

// 9. Vanilla Java 26.3 canSurvive() support checks for redstone_wire and repeater.
fn test_unsupported_wire_and_repeater_cansurvive() {
    var w = world::World {};
    make_flat_world(w);

    let rep = state_id("minecraft:repeater[delay=2,facing=west,locked=false,powered=false]");

    // 9a. Floating redstone_wire & repeater over y=63 air break to minecraft:air on update,
    //     leaving the downstream redstone_lamp unlit (matches redstone_repeater_chain_and_lamp oracle).
    world::set_block(w, 10, 64, 6, blocks::REDSTONE_TORCH);
    world::set_block(w, 11, 64, 6, blocks::REDSTONE_WIRE);
    world::set_block(w, 12, 64, 6, rep);
    world::set_block(w, 13, 64, 6, blocks::REDSTONE_LAMP);
    assert(world::get_block(w, 11, 63, 6) == blocks::AIR);
    assert(world::get_block(w, 12, 63, 6) == blocks::AIR);

    var chg: redstone::ChangedBlock[>..] = [];
    var tnt: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_collect(w, 10, 64, 6, chg, tnt);

    assert(world::get_block(w, 11, 64, 6) == blocks::AIR);
    assert(world::get_block(w, 12, 64, 6) == blocks::AIR);
    assert(world::get_block(w, 13, 64, 6) == blocks::REDSTONE_LAMP);
    var saw_wire_air = false;
    var saw_rep_air = false;
    for c in chg {
        if c.x == 11 && c.y == 64 && c.z == 6 && c.state == blocks::AIR { saw_wire_air = true; }
        if c.x == 12 && c.y == 64 && c.z == 6 && c.state == blocks::AIR { saw_rep_air = true; }
    }
    assert(saw_wire_air);
    assert(saw_rep_air);

    advance_ticks(w, 10);
    assert(world::get_block(w, 13, 64, 6) == blocks::REDSTONE_LAMP);

    // 9b. Valid circuit on solid floor (y=63 stone) survives and lights the lamp after 4 ticks (delay=2).
    place_support_floor(w, 10, 13, 63, 12, 12);
    world::set_block(w, 10, 64, 12, blocks::REDSTONE_TORCH);
    world::set_block(w, 11, 64, 12, blocks::REDSTONE_WIRE);
    world::set_block(w, 12, 64, 12, rep);
    world::set_block(w, 13, 64, 12, blocks::REDSTONE_LAMP);
    let _ = redstone::propagate_from(w, 10, 64, 12);
    assert(redstone::is_redstone_wire(world::get_block(w, 11, 64, 12)));
    assert(redstone::wire_power_of(world::get_block(w, 11, 64, 12)) == 15);
    assert(redstone::is_repeater(world::get_block(w, 12, 64, 12)));

    advance_ticks(w, 4);
    assert(redstone::get_prop_bool(world::get_block(w, 12, 64, 12), "powered"));
    assert(world::get_block(w, 13, 64, 12) == blocks::REDSTONE_LAMP_LIT);

    // 9c. Removing support blocks below a live wire and powered repeater breaks them to air
    //     and unpowers the downstream lamp.
    world::set_block(w, 11, 63, 12, blocks::AIR);
    let _ = redstone::propagate_from(w, 11, 63, 12);
    assert(world::get_block(w, 11, 64, 12) == blocks::AIR);

    world::set_block(w, 12, 63, 12, blocks::AIR);
    let _ = redstone::propagate_from(w, 12, 63, 12);
    assert(world::get_block(w, 12, 64, 12) == blocks::AIR);
    advance_ticks(w, 4);
    assert(world::get_block(w, 13, 64, 12) == blocks::REDSTONE_LAMP);
}

// 10. BP8: Destroyable blocks, slime/honey/glazed terracotta adhesion, QC, 1-tick spitting & B36 2-tick lifecycle.
fn test_bp8_pistons_slime_honey_destroy_qc_spit_b36() {
    var w = world::World {};
    make_flat_world(w);
    redstone::reset_piston_runtime_state();
    place_support_floor(w, 0, 20, 4, 140, 149);

    let piston_e = state_id("minecraft:piston[extended=false,facing=east]");
    let sticky_e = state_id("minecraft:sticky_piston[extended=false,facing=east]");
    let rb = blocks::id_by_name("minecraft:redstone_block");
    let slime = blocks::id_by_name("minecraft:slime_block");
    let honey = blocks::id_by_name("minecraft:honey_block");
    let terracotta = blocks::id_by_name("minecraft:magenta_glazed_terracotta");
    let torch = blocks::id_by_name("minecraft:torch");
    let dandelion = blocks::id_by_name("minecraft:dandelion");
    let lever_off = state_id("minecraft:lever[face=floor,facing=north,powered=false]");
    let stone_btn = state_id("minecraft:stone_button[face=floor,facing=north,powered=false]");

    // 10a. Destroyable blocks (torch, redstone_wire, lever, button, flower) are broken to air, NOT pushed
    let destroyables: u16[5] = [torch, blocks::REDSTONE_WIRE, lever_off, stone_btn, dandelion];
    for idx in 5 {
        let z: i32 = 140 + (idx as i32) * 2;
        world::set_block(w, 2, 5, z, piston_e);
        world::set_block(w, 3, 5, z, destroyables[idx]);
        world::set_block(w, 1, 5, z, rb);
        let _ = redstone::propagate_from(w, 1, 5, z);
        advance_ticks(w, 2);
        assert(redstone::get_prop_bool(world::get_block(w, 2, 5, z), "extended"));
        assert(redstone::is_piston_head(world::get_block(w, 3, 5, z)));
        assert(world::get_block(w, 4, 5, z) == blocks::AIR);
    }

    // 10b. Slime sticks to stone, does NOT stick to honey or glazed terracotta
    world::set_block(w, 2, 5, 154, sticky_e);
    world::set_block(w, 3, 5, 154, slime);
    world::set_block(w, 3, 6, 154, blocks::STONE);
    world::set_block(w, 3, 5, 155, honey);
    world::set_block(w, 3, 5, 153, terracotta);
    world::set_block(w, 1, 5, 154, rb);
    let _ = redstone::propagate_from(w, 1, 5, 154);
    // Tick 0 & Tick 1: B36 moving_piston in flight
    assert(redstone::is_moving_piston(world::get_block(w, 4, 5, 154)));
    assert(redstone::is_moving_piston(world::get_block(w, 4, 6, 154)));
    advance_ticks(w, 1);
    assert(redstone::is_moving_piston(world::get_block(w, 4, 5, 154)));
    // Tick 2: B36 settles to slime + stone; honey & terracotta did NOT move
    advance_ticks(w, 1);
    assert(redstone::is_piston_head(world::get_block(w, 3, 5, 154)));
    assert(world::get_block(w, 4, 5, 154) == slime);
    assert(world::get_block(w, 4, 6, 154) == blocks::STONE);
    assert(world::get_block(w, 3, 5, 155) == honey);
    assert(world::get_block(w, 4, 5, 155) == blocks::AIR);
    assert(world::get_block(w, 3, 5, 153) == terracotta);
    assert(world::get_block(w, 4, 5, 153) == blocks::AIR);

    // Retract sticky piston: pulls BOTH slime and stone back
    world::set_block(w, 1, 5, 154, blocks::AIR);
    let _ = redstone::propagate_from(w, 1, 5, 154);
    advance_ticks(w, 2);
    assert(world::get_block(w, 3, 5, 154) == slime);
    assert(world::get_block(w, 3, 6, 154) == blocks::STONE);
    assert(world::get_block(w, 4, 5, 154) == blocks::AIR);
    assert(world::get_block(w, 4, 6, 154) == blocks::AIR);

    // 10c. Honey sticks to oak_planks (push & pull)
    world::set_block(w, 2, 5, 160, sticky_e);
    world::set_block(w, 3, 5, 160, honey);
    world::set_block(w, 3, 6, 160, blocks::OAK_PLANKS);
    world::set_block(w, 1, 5, 160, rb);
    let _ = redstone::propagate_from(w, 1, 5, 160);
    advance_ticks(w, 2);
    assert(world::get_block(w, 4, 5, 160) == honey);
    assert(world::get_block(w, 4, 6, 160) == blocks::OAK_PLANKS);
    world::set_block(w, 1, 5, 160, blocks::AIR);
    let _ = redstone::propagate_from(w, 1, 5, 160);
    advance_ticks(w, 2);
    assert(world::get_block(w, 3, 5, 160) == honey);
    assert(world::get_block(w, 3, 6, 160) == blocks::OAK_PLANKS);
    assert(world::get_block(w, 4, 6, 160) == blocks::AIR);

    // 10d. Glazed terracotta PUSH_ONLY: pushed forward, NEVER pulled back by sticky piston
    world::set_block(w, 2, 5, 166, sticky_e);
    world::set_block(w, 3, 5, 166, terracotta);
    world::set_block(w, 1, 5, 166, rb);
    let _ = redstone::propagate_from(w, 1, 5, 166);
    advance_ticks(w, 2);
    assert(world::get_block(w, 4, 5, 166) == terracotta);
    world::set_block(w, 1, 5, 166, blocks::AIR);
    let _ = redstone::propagate_from(w, 1, 5, 166);
    advance_ticks(w, 2);
    assert(world::get_block(w, 3, 5, 166) == blocks::AIR);
    assert(world::get_block(w, 4, 5, 166) == terracotta);

    // 10e. Quasi-connectivity (QC): redstone_block 2 blocks above (y+2) powers piston on neighbor update
    world::set_block(w, 2, 5, 172, piston_e);
    world::set_block(w, 3, 5, 172, blocks::STONE);
    world::set_block(w, 2, 7, 172, rb);
    // Block update adjacent to piston wakes it up -> QC detects power entering (2, 6, 172) from (2, 7, 172)
    world::set_block(w, 2, 5, 173, blocks::STONE);
    let _ = redstone::propagate_from(w, 2, 5, 173);
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block(w, 2, 5, 172), "extended"));
    assert(redstone::is_piston_head(world::get_block(w, 3, 5, 172)));
    assert(world::get_block(w, 4, 5, 172) == blocks::STONE);

    // 10f. 1-tick / 2-game-tick observer pulse sticky piston block spitting
    let obs_w = state_id("minecraft:observer[facing=west,powered=false]");
    let gold = blocks::id_by_name("minecraft:gold_block");
    world::set_block(w, 2, 5, 178, obs_w);
    world::set_block(w, 3, 5, 178, sticky_e);
    world::set_block(w, 4, 5, 178, gold);
    // Trigger observer -> 2gt pulse starts at tick +2, ends at tick +4 while B36 is in flight -> spits gold_block!
    world::set_block(w, 1, 5, 178, blocks::STONE);
    let _ = redstone::propagate_from(w, 1, 5, 178);
    advance_ticks(w, 6);
    assert(!redstone::get_prop_bool(world::get_block(w, 3, 5, 178), "extended"));
    assert(world::get_block(w, 4, 5, 178) == blocks::AIR);
    assert(world::get_block(w, 5, 5, 178) == gold);

    // 10g. Backward sticky pull chain stops at non-sticky stone (slime -> stone -> slime must NOT pull trailing slime)
    // Piston at (4, 5, 184) facing east pushes slime at (5, 5, 184) -> lateral slime at (5, 6, 184) pulls stone at (4, 6, 184),
    // but must NOT pull slime at (3, 6, 184) through the non-sticky stone at (4, 6, 184).
    world::set_block(w, 4, 5, 184, piston_e);
    world::set_block(w, 5, 5, 184, slime);
    world::set_block(w, 5, 6, 184, slime);
    world::set_block(w, 4, 6, 184, blocks::STONE);
    world::set_block(w, 3, 6, 184, slime);
    world::set_block(w, 3, 5, 184, rb);
    let _ = redstone::propagate_from(w, 3, 5, 184);
    advance_ticks(w, 2);
    assert(world::get_block(w, 6, 5, 184) == slime);
    assert(world::get_block(w, 6, 6, 184) == slime);
    assert(world::get_block(w, 5, 6, 184) == blocks::STONE);
    // Trailing slime behind stone stayed put at (3, 6, 184)!
    assert(world::get_block(w, 3, 6, 184) == slime);
    assert(world::get_block(w, 4, 6, 184) == blocks::AIR);

    // 10h. Cyclic 2x2 slime assembly does not duplicate entries in to_push and pushes cleanly
    world::set_block(w, 2, 5, 190, piston_e);
    world::set_block(w, 3, 5, 190, slime);
    world::set_block(w, 4, 5, 190, slime);
    world::set_block(w, 3, 6, 190, slime);
    world::set_block(w, 4, 6, 190, slime);
    world::set_block(w, 1, 5, 190, rb);
    let _ = redstone::propagate_from(w, 1, 5, 190);
    advance_ticks(w, 2);
    assert(redstone::is_piston_head(world::get_block(w, 3, 5, 190)));
    assert(world::get_block(w, 4, 5, 190) == slime);
    assert(world::get_block(w, 5, 5, 190) == slime);
    assert(world::get_block(w, 3, 6, 190) == blocks::AIR);
    assert(world::get_block(w, 4, 6, 190) == slime);
    assert(world::get_block(w, 5, 6, 190) == slime);
}

// 11. Step-up wire guard: solid opaque block above lower wire cuts step-up; transparent block preserves it.
fn test_step_up_wire_guard() {
    var w = world::World {};
    make_flat_world(w);
    place_support_floor(w, 0, 5, 4, 10, 20);

    let rb = blocks::id_by_name("minecraft:redstone_block");
    assert(rb != blocks::AIR);

    // 11a. Baseline: air above lower wire at (1, 5, 10) allows step-up to (2, 6, 10) and step-down to (3, 5, 10)
    world::set_block(w, 0, 5, 10, rb);
    world::set_block(w, 1, 5, 10, blocks::REDSTONE_WIRE);
    world::set_block(w, 2, 5, 10, blocks::STONE);
    world::set_block(w, 2, 6, 10, blocks::REDSTONE_WIRE);
    world::set_block(w, 3, 5, 10, blocks::REDSTONE_WIRE);
    assert(redstone::wire_can_propagate_up(w, 1, 5, 10, redstone::DIR_EAST));
    let _ = redstone::propagate_from(w, 0, 5, 10);
    assert(redstone::wire_side_prop(world::get_block(w, 1, 5, 10), redstone::DIR_EAST) == redstone::WIRE_UP);
    assert(redstone::wire_power_of(world::get_block(w, 1, 5, 10)) == 15);
    assert(redstone::wire_power_of(world::get_block(w, 2, 6, 10)) == 14);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 10)) == 13);

    // 11b. Solid opaque block (STONE) directly above lower wire at (1, 6, 10) guards & cuts step-up
    world::set_block(w, 1, 6, 10, blocks::STONE);
    assert(!redstone::wire_can_propagate_up(w, 1, 5, 10, redstone::DIR_EAST));
    let _, east_guarded, _, _ = redstone::compute_wire_connections(w, 1, 5, 10);
    assert(east_guarded != redstone::WIRE_UP);
    let _ = redstone::propagate_from(w, 1, 5, 10);
    assert(redstone::wire_side_prop(world::get_block(w, 1, 5, 10), redstone::DIR_EAST) != redstone::WIRE_UP);
    assert(redstone::wire_power_of(world::get_block(w, 2, 6, 10)) == 0);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 10)) == 0);

    // 11c. Replacing ceiling with transparent GLASS restores step-up connection and power
    world::set_block(w, 1, 6, 10, blocks::GLASS);
    assert(redstone::wire_can_propagate_up(w, 1, 5, 10, redstone::DIR_EAST));
    let _ = redstone::propagate_from(w, 0, 5, 10);
    assert(redstone::wire_side_prop(world::get_block(w, 1, 5, 10), redstone::DIR_EAST) == redstone::WIRE_UP);
    assert(redstone::wire_power_of(world::get_block(w, 2, 6, 10)) == 14);
    assert(redstone::wire_power_of(world::get_block(w, 3, 5, 10)) == 13);

    // 11d. Transparent diode block (GLASS) under upper wire allows upward propagation, blocks downward
    world::set_block(w, 0, 5, 20, rb);
    world::set_block(w, 1, 5, 20, blocks::REDSTONE_WIRE);
    world::set_block(w, 2, 5, 20, blocks::GLASS);
    world::set_block(w, 2, 6, 20, blocks::REDSTONE_WIRE);
    assert(redstone::wire_can_propagate_up(w, 1, 5, 20, redstone::DIR_EAST));
    assert(!redstone::wire_can_propagate_down(w, 2, 6, 20, redstone::DIR_WEST));
}

// 12. Quasi-connectivity (QC) air-gap: pistons, dispensers, and droppers vs non-QC crafter.
fn test_quasi_connectivity_air_gap() {
    var w = world::World {};
    make_flat_world(w);
    redstone::reset_piston_runtime_state();

    let rb = blocks::id_by_name("minecraft:redstone_block");
    let piston_e = state_id("minecraft:piston[extended=false,facing=east]");
    let disp_e = state_id("minecraft:dispenser[facing=east,triggered=false]");
    let drop_e = state_id("minecraft:dropper[facing=east,triggered=false]");
    let crafter = blocks::id_by_name("minecraft:crafter");
    assert(rb != blocks::AIR && crafter != blocks::AIR);

    // 12a. Piston QC across vertical air-gap: (2, 6, 10) is AIR, power at (2, 7, 10)
    world::set_block(w, 2, 5, 10, piston_e);
    world::set_block(w, 3, 5, 10, blocks::STONE);
    world::set_block(w, 2, 6, 10, blocks::AIR);
    world::set_block(w, 2, 7, 10, rb);
    assert(world::get_block(w, 2, 6, 10) == blocks::AIR);
    assert(redstone::is_piston_powered(w, 2, 5, 10, redstone::DIR_EAST));
    // Adjacent block update wakes piston -> extends and pushes STONE
    world::set_block(w, 2, 5, 11, blocks::STONE);
    let _ = redstone::propagate_from(w, 2, 5, 11);
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block(w, 2, 5, 10), "extended"));
    assert(redstone::is_piston_head(world::get_block(w, 3, 5, 10)));
    assert(world::get_block(w, 4, 5, 10) == blocks::STONE);

    // Removing power above air-gap + neighbor update retracts piston
    world::set_block(w, 2, 7, 10, blocks::AIR);
    assert(!redstone::is_piston_powered(w, 2, 5, 10, redstone::DIR_EAST));
    world::set_block(w, 2, 5, 11, blocks::AIR);
    let _ = redstone::propagate_from(w, 2, 5, 11);
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block(w, 2, 5, 10), "extended"));

    // 12b. Piston QC across diagonal air-gap: (2, 6, 20) is AIR, power at (1, 6, 20)
    world::set_block(w, 2, 5, 20, piston_e);
    world::set_block(w, 2, 6, 20, blocks::AIR);
    world::set_block(w, 1, 6, 20, rb);
    assert(redstone::is_piston_powered(w, 2, 5, 20, redstone::DIR_EAST));
    world::set_block(w, 2, 5, 21, blocks::STONE);
    let _ = redstone::propagate_from(w, 2, 5, 21);
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block(w, 2, 5, 20), "extended"));

    // 12c. Dispenser QC across vertical air-gap: (2, 6, 30) is AIR, power at (2, 7, 30)
    world::set_block(w, 2, 5, 30, disp_e);
    world::set_block(w, 2, 6, 30, blocks::AIR);
    world::set_block(w, 2, 7, 30, rb);
    assert(redstone::is_qc_powered(w, 2, 5, 30));
    assert(redstone::update_dispenser_or_dropper(w, 2, 5, 30));
    assert(redstone::get_prop_bool(world::get_block(w, 2, 5, 30), "triggered"));

    // Falling edge clears dispenser triggered state
    world::set_block(w, 2, 7, 30, blocks::AIR);
    assert(!redstone::is_qc_powered(w, 2, 5, 30));
    let _ = redstone::update_dispenser_or_dropper(w, 2, 5, 30);
    assert(!redstone::get_prop_bool(world::get_block(w, 2, 5, 30), "triggered"));

    // 12d. Dropper QC across diagonal air-gap: (2, 6, 40) is AIR, power at (1, 6, 40)
    world::set_block(w, 2, 5, 40, drop_e);
    world::set_block(w, 2, 6, 40, blocks::AIR);
    world::set_block(w, 1, 6, 40, rb);
    assert(redstone::is_qc_powered(w, 2, 5, 40));
    assert(redstone::update_dispenser_or_dropper(w, 2, 5, 40));
    assert(redstone::get_prop_bool(world::get_block(w, 2, 5, 40), "triggered"));

    // 12e. Vanilla non-QC contrast: Crafter does NOT trigger via air-gap QC
    world::set_block(w, 2, 5, 50, crafter);
    world::set_block(w, 2, 6, 50, blocks::AIR);
    world::set_block(w, 2, 7, 50, rb);
    assert(!redstone::update_crafter_redstone(w, 2, 5, 50));
    assert(!redstone::get_prop_bool(world::get_block(w, 2, 5, 50), "triggered"));
}

// 13. Redstone dust dot <-> cross behavior: state classification, directional power, and preservation.
fn test_redstone_dust_dot_cross_behavior() {
    var w = world::World {};
    make_flat_world(w);
    place_support_floor(w, 4, 7, 4, 9, 11);

    // 13a. Dot vs Cross state classification & directional power routing
    let dot15, ok_dot = redstone::build_wire_state(
        redstone::WIRE_NONE,
        redstone::WIRE_NONE,
        redstone::WIRE_NONE,
        redstone::WIRE_NONE,
        15,
    );
    let cross15, ok_cross = redstone::build_wire_state(
        redstone::WIRE_SIDE,
        redstone::WIRE_SIDE,
        redstone::WIRE_SIDE,
        redstone::WIRE_SIDE,
        15,
    );
    assert(ok_dot && ok_cross);
    assert(redstone::is_wire_dot(dot15));
    assert(!redstone::is_wire_dot(cross15));

    // Dot powers ONLY DIR_DOWN, never horizontal sides; Cross powers DIR_DOWN + all 4 horizontal sides
    assert(redstone::wire_points_to(dot15, redstone::DIR_DOWN));
    assert(!redstone::wire_points_to(dot15, redstone::DIR_NORTH));
    assert(!redstone::wire_points_to(dot15, redstone::DIR_EAST));
    assert(!redstone::wire_points_to(dot15, redstone::DIR_SOUTH));
    assert(!redstone::wire_points_to(dot15, redstone::DIR_WEST));

    assert(redstone::wire_points_to(cross15, redstone::DIR_DOWN));
    assert(redstone::wire_points_to(cross15, redstone::DIR_NORTH));
    assert(redstone::wire_points_to(cross15, redstone::DIR_EAST));
    assert(redstone::wire_points_to(cross15, redstone::DIR_SOUTH));
    assert(redstone::wire_points_to(cross15, redstone::DIR_WEST));

    // 13b. Isolated wire powered from below via strongly-powered STONE:
    //      Dot stays a dot and does NOT light adjacent east lamp; Cross lights adjacent east lamp.
    world::set_block(w, 5, 3, 10, blocks::REDSTONE_TORCH);
    world::set_block(w, 5, 4, 10, blocks::STONE);
    world::set_block(w, 6, 5, 10, blocks::REDSTONE_LAMP);

    // Start as dot
    world::set_block(w, 5, 5, 10, dot15);
    let dn, de, ds, dw = redstone::compute_wire_connections(w, 5, 5, 10);
    assert(dn == redstone::WIRE_NONE && de == redstone::WIRE_NONE && ds == redstone::WIRE_NONE && dw == redstone::WIRE_NONE);
    let _ = redstone::propagate_from(w, 5, 3, 10);
    assert(redstone::is_wire_dot(world::get_block(w, 5, 5, 10)));
    assert(redstone::wire_power_of(world::get_block(w, 5, 5, 10)) == 15);
    assert(world::get_block(w, 6, 5, 10) == blocks::REDSTONE_LAMP);

    // Toggle to cross -> stays cross and lights adjacent east lamp
    world::set_block(w, 5, 5, 10, cross15);
    let cn, ce, cs, cw = redstone::compute_wire_connections(w, 5, 5, 10);
    assert(cn == redstone::WIRE_SIDE && ce == redstone::WIRE_SIDE && cs == redstone::WIRE_SIDE && cw == redstone::WIRE_SIDE);
    let _ = redstone::propagate_from(w, 5, 5, 10);
    assert(!redstone::is_wire_dot(world::get_block(w, 5, 5, 10)));
    assert(redstone::wire_power_of(world::get_block(w, 5, 5, 10)) == 15);
    assert(world::get_block(w, 6, 5, 10) == blocks::REDSTONE_LAMP_LIT);

    // Toggle back to dot -> lamp turns off after 4-tick delay
    world::set_block(w, 5, 5, 10, dot15);
    let _ = redstone::propagate_from(w, 5, 5, 10);
    assert(redstone::is_wire_dot(world::get_block(w, 5, 5, 10)));
    advance_ticks(w, 4);
    assert(world::get_block(w, 6, 5, 10) == blocks::REDSTONE_LAMP);
}

// 14. Sculk sensor / calibrated sculk sensor & crafter comparator output signal strength.
fn test_sculk_and_crafter_comparator_signal() {
    var w = world::World {};
    make_flat_world(w);
    place_support_floor(w, 0, 5, 4, 10, 22);

    let comp_cmp = state_id("minecraft:comparator[facing=west,mode=compare,powered=false]");
    let comp_sub = state_id("minecraft:comparator[facing=west,mode=subtract,powered=false]");
    let wire5 = state_id("minecraft:redstone_wire[east=none,north=side,power=5,south=side,west=none]");
    let wire12 = state_id("minecraft:redstone_wire[east=none,north=side,power=12,south=side,west=none]");

    // 14a. Crafter comparator signal (0..9 = occupied + disabled slots) routed through comparator
    var cr = crafting::CrafterData {};
    assert(crafting::crafter_comparator_signal(cr) == 0);

    // Disable 3 slots -> signal 3
    assert(crafting::crafter_toggle_slot(cr, 0));
    assert(crafting::crafter_toggle_slot(cr, 4));
    assert(crafting::crafter_toggle_slot(cr, 8));
    assert(crafting::crafter_comparator_signal(cr) == 3);

    // Insert 2 items into enabled empty slots (1 and 2) -> signal 5
    assert(crafting::crafter_insert_one(cr, item::ITEM_STONE));
    assert(crafting::crafter_insert_one(cr, item::ITEM_STONE));
    assert(crafting::crafter_comparator_signal(cr) == 5);

    // Disable remaining 4 empty slots (3, 5, 6, 7) -> full signal 9
    assert(crafting::crafter_toggle_slot(cr, 3));
    assert(crafting::crafter_toggle_slot(cr, 5));
    assert(crafting::crafter_toggle_slot(cr, 6));
    assert(crafting::crafter_toggle_slot(cr, 7));
    let cr_sig = crafting::crafter_comparator_signal(cr);
    assert(cr_sig == 9);

    world::set_block(w, 1, 5, 10, comp_cmp);
    world::set_block(w, 1, 5, 11, wire5);
    assert(redstone::compute_comparator_output(w, 1, 5, 10, comp_cmp, cr_sig) == 9);
    world::set_block(w, 1, 5, 10, comp_sub);
    assert(redstone::compute_comparator_output(w, 1, 5, 10, comp_sub, cr_sig) == 4);
    world::set_block(w, 1, 5, 11, wire12);
    assert(redstone::compute_comparator_output(w, 1, 5, 10, comp_cmp, cr_sig) == 0);
    assert(redstone::compute_comparator_output(w, 1, 5, 10, comp_sub, cr_sig) == 0);

    // 14b. Sculk Sensor & Calibrated Sculk Sensor blockstate power & comparator output signal
    let sculk_base = blocks::id_by_name("minecraft:sculk_sensor");
    let cal_sculk_base = blocks::id_by_name("minecraft:calibrated_sculk_sensor");
    assert(sculk_base != blocks::AIR);
    assert(cal_sculk_base != blocks::AIR);

    let sculk_8, ok_s8 = redstone::set_prop_int(sculk_base, "power", 8);
    let cal_11, ok_c11 = redstone::set_prop_int(cal_sculk_base, "power", 11);
    assert(ok_s8 && ok_c11);
    let sculk_sig = redstone::get_prop_int(sculk_8, "power", 0);
    let cal_sig = redstone::get_prop_int(cal_11, "power", 0);
    assert(sculk_sig == 8);
    assert(cal_sig == 11);

    world::set_block(w, 0, 5, 20, sculk_8);
    world::set_block(w, 1, 5, 20, comp_cmp);
    world::set_block(w, 1, 5, 21, wire5);
    assert(redstone::compute_comparator_output(w, 1, 5, 20, comp_cmp, sculk_sig) == 8);
    assert(redstone::compute_comparator_output(w, 1, 5, 20, comp_sub, sculk_sig) == 3);

    world::set_block(w, 0, 5, 20, cal_11);
    assert(redstone::compute_comparator_output(w, 1, 5, 20, comp_cmp, cal_sig) == 11);
    assert(redstone::compute_comparator_output(w, 1, 5, 20, comp_sub, cal_sig) == 6);
    world::set_block(w, 1, 5, 21, wire12);
    assert(redstone::compute_comparator_output(w, 1, 5, 20, comp_cmp, cal_sig) == 0);
    assert(redstone::compute_comparator_output(w, 1, 5, 20, comp_sub, cal_sig) == 0);
}

// 15. Vanilla right-click dot <-> cross toggle via interact_block and 20-tick daylight detector interval.
fn test_interact_dot_cross_toggle_and_daylight_interval() {
    assert(redstone::DAYLIGHT_DETECTOR_TICK_INTERVAL == 20);

    var w = world::World {};
    make_flat_world(w);
    place_support_floor(w, 3, 7, 4, 9, 11);

    let dot15, ok_dot = redstone::build_wire_state(
        redstone::WIRE_NONE,
        redstone::WIRE_NONE,
        redstone::WIRE_NONE,
        redstone::WIRE_NONE,
        15,
    );
    assert(ok_dot);

    // Strongly-powered STONE beneath isolated wire at (5,5,10) with adjacent east lamp at (6,5,10)
    world::set_block(w, 5, 3, 10, blocks::REDSTONE_TORCH);
    world::set_block(w, 5, 4, 10, blocks::STONE);
    world::set_block(w, 5, 5, 10, dot15);
    world::set_block(w, 6, 5, 10, blocks::REDSTONE_LAMP);
    let _ = redstone::propagate_from(w, 5, 3, 10);
    assert(redstone::is_wire_dot(world::get_block(w, 5, 5, 10)));
    assert(world::get_block(w, 6, 5, 10) == blocks::REDSTONE_LAMP);

    // Right-click isolated dot -> toggles to 4-way cross, preserves power 15, lights east lamp
    assert(redstone::interact_block(w, 5, 5, 10));
    let toggled_cross = world::get_block(w, 5, 5, 10);
    assert(!redstone::is_wire_dot(toggled_cross));
    assert(redstone::wire_side_prop(toggled_cross, redstone::DIR_NORTH) == redstone::WIRE_SIDE);
    assert(redstone::wire_side_prop(toggled_cross, redstone::DIR_EAST) == redstone::WIRE_SIDE);
    assert(redstone::wire_side_prop(toggled_cross, redstone::DIR_SOUTH) == redstone::WIRE_SIDE);
    assert(redstone::wire_side_prop(toggled_cross, redstone::DIR_WEST) == redstone::WIRE_SIDE);
    assert(redstone::wire_power_of(toggled_cross) == 15);
    assert(world::get_block(w, 6, 5, 10) == blocks::REDSTONE_LAMP_LIT);

    // Right-click isolated cross -> toggles back to dot, preserves power 15, lamp turns off after 4t
    assert(redstone::interact_block(w, 5, 5, 10));
    let toggled_dot = world::get_block(w, 5, 5, 10);
    assert(redstone::is_wire_dot(toggled_dot));
    assert(redstone::wire_power_of(toggled_dot) == 15);
    advance_ticks(w, 4);
    assert(world::get_block(w, 6, 5, 10) == blocks::REDSTONE_LAMP);

    // Non-isolated wire (adjacent wire on west) rejects dot/cross toggle
    world::set_block(w, 4, 5, 10, blocks::REDSTONE_WIRE);
    let _ = redstone::propagate_from(w, 5, 5, 10);
    assert(!redstone::interact_block(w, 5, 5, 10));
}

// 16. BH-R1-036: Opposing & orthogonal pistons cannot destroy piston_head or moving_piston.
fn test_bh_r1_036_piston_head_immovable() {
    let phead_e = state_id("minecraft:piston_head[facing=east,short=false,type=normal]");
    let mpiston_e = state_id("minecraft:moving_piston[facing=east,type=normal]");
    let ext_piston_e = state_id("minecraft:piston[extended=true,facing=east]");
    assert(redstone::is_immovable_by_piston(phead_e));
    assert(!redstone::is_destroyable_by_piston(phead_e));
    assert(redstone::is_immovable_by_piston(mpiston_e));
    assert(!redstone::is_destroyable_by_piston(mpiston_e));
    assert(redstone::is_immovable_by_piston(ext_piston_e));
    assert(!redstone::is_destroyable_by_piston(ext_piston_e));

    // Legitimate mob heads, skulls, and beds remain destroyable.
    let zhead = blocks::id_by_name("minecraft:zombie_head");
    let sskull = blocks::id_by_name("minecraft:skeleton_skull");
    let rbed = blocks::id_by_name("minecraft:red_bed");
    assert(zhead != blocks::AIR && sskull != blocks::AIR && rbed != blocks::AIR);
    assert(redstone::is_destroyable_by_piston(zhead));
    assert(redstone::is_destroyable_by_piston(sskull));
    assert(redstone::is_destroyable_by_piston(rbed));

    var w = world::World {};
    make_flat_world(w);
    redstone::reset_piston_runtime_state();

    let rb = blocks::id_by_name("minecraft:redstone_block");
    let piston_e = state_id("minecraft:piston[extended=false,facing=east]");
    let piston_w = state_id("minecraft:piston[extended=false,facing=west]");
    let piston_n = state_id("minecraft:piston[extended=false,facing=north]");

    // 16a. Direct opposing piston blocked by in-flight B36 moving_piston and settled piston_head.
    world::set_block(w, 2, 5, 200, piston_e);
    world::set_block(w, 4, 5, 200, piston_w);
    world::set_block(w, 1, 5, 200, rb);
    let _ = redstone::propagate_from(w, 1, 5, 200);
    assert(redstone::is_moving_piston(world::get_block(w, 3, 5, 200)));

    world::set_block(w, 5, 5, 200, rb);
    let _ = redstone::propagate_from(w, 5, 5, 200);
    assert(!redstone::get_prop_bool(world::get_block(w, 4, 5, 200), "extended"));

    advance_ticks(w, 2);
    assert(world::get_block(w, 3, 5, 200) == phead_e);
    assert(!redstone::get_prop_bool(world::get_block(w, 4, 5, 200), "extended"));

    let _ = redstone::propagate_from(w, 5, 5, 200);
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block(w, 2, 5, 200), "extended"));
    assert(world::get_block(w, 3, 5, 200) == phead_e);
    assert(!redstone::get_prop_bool(world::get_block(w, 4, 5, 200), "extended"));

    // 16b. Indirect orthogonal push (stone into piston_head) blocked in add_block_line_dim.
    world::set_block(w, 10, 5, 200, piston_e);
    world::set_block(w, 9, 5, 200, rb);
    let _ = redstone::propagate_from(w, 9, 5, 200);
    advance_ticks(w, 2);
    assert(world::get_block(w, 11, 5, 200) == phead_e);

    world::set_block(w, 11, 5, 201, blocks::STONE);
    world::set_block(w, 11, 5, 202, piston_n);
    world::set_block(w, 11, 5, 203, rb);
    let _ = redstone::propagate_from(w, 11, 5, 203);
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block(w, 11, 5, 202), "extended"));
    assert(world::get_block(w, 11, 5, 201) == blocks::STONE);
    assert(world::get_block(w, 11, 5, 200) == phead_e);
    assert(redstone::get_prop_bool(world::get_block(w, 10, 5, 200), "extended"));
}

// 17. BH-R1-037: minecraft:budding_amethyst has PushReaction.DESTROY (broken on push, ignored on sticky retract).
fn test_bh_r1_037_budding_amethyst_destroyable() {
    let budding = blocks::id_by_name("minecraft:budding_amethyst");
    let amethyst_blk = blocks::id_by_name("minecraft:amethyst_block");
    assert(budding != blocks::AIR && amethyst_blk != blocks::AIR);
    assert(redstone::is_destroyable_by_piston(budding));
    assert(!redstone::is_immovable_by_piston(budding));
    assert(!redstone::is_destroyable_by_piston(amethyst_blk));
    assert(!redstone::is_immovable_by_piston(amethyst_blk));

    var w = world::World {};
    make_flat_world(w);
    redstone::reset_piston_runtime_state();

    let rb = blocks::id_by_name("minecraft:redstone_block");
    let piston_e = state_id("minecraft:piston[extended=false,facing=east]");
    let sticky_e = state_id("minecraft:sticky_piston[extended=false,facing=east]");

    // 17a. Direct push destroys budding_amethyst to air instead of pushing it.
    world::set_block(w, 2, 5, 10, piston_e);
    world::set_block(w, 3, 5, 10, budding);
    world::set_block(w, 1, 5, 10, rb);
    let _ = redstone::propagate_from(w, 1, 5, 10);
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block(w, 2, 5, 10), "extended"));
    assert(redstone::is_piston_head(world::get_block(w, 3, 5, 10)));
    assert(world::get_block(w, 4, 5, 10) == blocks::AIR);

    // 17b. Indirect push (piston -> stone -> budding_amethyst) destroys budding_amethyst.
    world::set_block(w, 2, 5, 16, piston_e);
    world::set_block(w, 3, 5, 16, blocks::STONE);
    world::set_block(w, 4, 5, 16, budding);
    world::set_block(w, 1, 5, 16, rb);
    let _ = redstone::propagate_from(w, 1, 5, 16);
    advance_ticks(w, 2);
    assert(redstone::is_piston_head(world::get_block(w, 3, 5, 16)));
    assert(world::get_block(w, 4, 5, 16) == blocks::STONE);
    assert(world::get_block(w, 5, 5, 16) == blocks::AIR);

    // 17c. Sticky piston retract neither pulls nor destroys budding_amethyst.
    world::set_block(w, 2, 5, 22, sticky_e);
    world::set_block(w, 1, 5, 22, rb);
    let _ = redstone::propagate_from(w, 1, 5, 22);
    advance_ticks(w, 2);
    assert(redstone::is_piston_head(world::get_block(w, 3, 5, 22)));

    world::set_block(w, 4, 5, 22, budding);
    world::set_block(w, 1, 5, 22, blocks::AIR);
    let _ = redstone::propagate_from(w, 1, 5, 22);
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block(w, 2, 5, 22), "extended"));
    assert(world::get_block(w, 3, 5, 22) == blocks::AIR);
    assert(world::get_block(w, 4, 5, 22) == budding);
}

// 18. BH-R1-038: Nether piston Y-bounds span full dimension build height 0..255 (above roof y>=128).
fn test_bh_r1_038_nether_piston_y_bounds() {
    assert(!redstone::piston_y_in_bounds(world::DIM_NETHER, -1));
    assert(redstone::piston_y_in_bounds(world::DIM_NETHER, 0));
    assert(redstone::piston_y_in_bounds(world::DIM_NETHER, 127));
    assert(redstone::piston_y_in_bounds(world::DIM_NETHER, 128));
    assert(redstone::piston_y_in_bounds(world::DIM_NETHER, 255));
    assert(!redstone::piston_y_in_bounds(world::DIM_NETHER, 256));

    assert(!redstone::piston_y_in_bounds(world::DIM_END, -1));
    assert(redstone::piston_y_in_bounds(world::DIM_END, 0));
    assert(redstone::piston_y_in_bounds(world::DIM_END, 255));
    assert(!redstone::piston_y_in_bounds(world::DIM_END, 256));

    assert(!redstone::piston_y_in_bounds(world::DIM_OVERWORLD, -65));
    assert(redstone::piston_y_in_bounds(world::DIM_OVERWORLD, -64));
    assert(redstone::piston_y_in_bounds(world::DIM_OVERWORLD, 319));
    assert(!redstone::piston_y_in_bounds(world::DIM_OVERWORLD, 320));

    var w = world::World {};
    make_flat_world(w);
    redstone::reset_piston_runtime_state();

    let rb = blocks::id_by_name("minecraft:redstone_block");
    let piston_e = state_id("minecraft:piston[extended=false,facing=east]");
    let piston_u = state_id("minecraft:piston[extended=false,facing=up]");

    // 18a. Horizontal push above Nether bedrock roof at y=128 succeeds.
    world::set_block_dim(w, world::DIM_NETHER, 4, 128, 2, blocks::AIR);
    world::set_block_dim(w, world::DIM_NETHER, 2, 128, 2, piston_e);
    world::set_block_dim(w, world::DIM_NETHER, 3, 128, 2, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 1, 128, 2, rb);
    let _ = redstone::propagate_from_dim(w, world::DIM_NETHER, 1, 128, 2);
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 2, 128, 2), "extended"));
    assert(redstone::is_piston_head(world::get_block_dim(w, world::DIM_NETHER, 3, 128, 2)));
    assert(world::get_block_dim(w, world::DIM_NETHER, 4, 128, 2) == blocks::STONE);

    // 18b. Upward push into y=255 succeeds in Nether.
    world::set_block_dim(w, world::DIM_NETHER, 2, 255, 8, blocks::AIR);
    world::set_block_dim(w, world::DIM_NETHER, 2, 253, 8, piston_u);
    world::set_block_dim(w, world::DIM_NETHER, 2, 254, 8, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 1, 253, 8, rb);
    let _ = redstone::propagate_from_dim(w, world::DIM_NETHER, 1, 253, 8);
    advance_ticks(w, 2);
    assert(redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 2, 253, 8), "extended"));
    assert(redstone::is_piston_head(world::get_block_dim(w, world::DIM_NETHER, 2, 254, 8)));
    assert(world::get_block_dim(w, world::DIM_NETHER, 2, 255, 8) == blocks::STONE);

    // 18c. Upward push past y=255 (into y=256) and head extension into y=256 are blocked.
    world::set_block_dim(w, world::DIM_NETHER, 6, 254, 8, piston_u);
    world::set_block_dim(w, world::DIM_NETHER, 6, 255, 8, blocks::STONE);
    world::set_block_dim(w, world::DIM_NETHER, 5, 254, 8, rb);
    let _ = redstone::propagate_from_dim(w, world::DIM_NETHER, 5, 254, 8);
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 6, 254, 8), "extended"));
    assert(world::get_block_dim(w, world::DIM_NETHER, 6, 255, 8) == blocks::STONE);

    world::set_block_dim(w, world::DIM_NETHER, 10, 255, 8, piston_u);
    world::set_block_dim(w, world::DIM_NETHER, 9, 255, 8, rb);
    let _ = redstone::propagate_from_dim(w, world::DIM_NETHER, 9, 255, 8);
    advance_ticks(w, 2);
    assert(!redstone::get_prop_bool(world::get_block_dim(w, world::DIM_NETHER, 10, 255, 8), "extended"));
}

fn run_all() {
    print("=== Area 05 Redstone & Pistons Tests ===");
    test_wire_power_connections_strong_weak_and_redirection();
    test_torch_inversion_and_burnout();
    test_repeater_delays_and_locking();
    test_comparator_compare_subtract_and_containers();
    test_observer_two_tick_pulse();
    test_pistons_push_limit_immovable_and_sticky();
    test_buttons_plates_doors_lamps_and_tnt();
    test_piston_facing_state_ids();
    test_unsupported_wire_and_repeater_cansurvive();
    test_bp8_pistons_slime_honey_destroy_qc_spit_b36();
    test_step_up_wire_guard();
    test_quasi_connectivity_air_gap();
    test_redstone_dust_dot_cross_behavior();
    test_sculk_and_crafter_comparator_signal();
    test_interact_dot_cross_toggle_and_daylight_interval();
    test_bh_r1_036_piston_head_immovable();
    test_bh_r1_037_budding_amethyst_destroyable();
    test_bh_r1_038_nether_piston_y_bounds();
    print("=== AREA 05 TESTS PASSED ===");
}

fn main() {
    run_all();
}
