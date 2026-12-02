// BP11 deterministic tests: Java 26.3 redstone device & container I/O semantics in interact.goose.
// Covers: dispenser/dropper (rising-edge 4t delay, quasi-connectivity, random non-empty slot),
// hopper (redstone-lock + 8-tick transfer cooldown), redstone lamp (instant ON, 4t turn-off delay),
// TNT redstone ignition (80t fuse), note block (instrument from block below + 25-pitch cycle),
// iron door/trapdoor (redstone-only), wooden door/trapdoor/fence gate toggle, bell rising-edge ring,
// and copper bulb (rising-edge toggle + comparator signal 15 when lit).

import std;
import lw from "../src";
import lw.core.config;
import lw.gameplay.blocks;
import lw.gameplay.item;
import lw.gameplay.container;
import lw.world.world;
import lw.world.redstone;

fn make_flat_world(w: world::World&) {
    var cfg = config::WorldConfig {};
    cfg.world_type = "superflat";
    cfg.persistence = false;
    world::init(w, cfg, 11026);
    redstone::reset_runtime_state();
}

fn state_id(s: const u8[:]) -> u16 {
    let id = blocks::id_by_state_str(s);
    assert(id >= 0);
    return id as u16;
}

fn has_due_at(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    for &st in w.due_redstone {
        if st.x == x && st.y == y && st.z == z {
            return true;
        }
    }
    return false;
}

// 1. Dispenser / Dropper: rising-edge 4-tick delay, quasi-connectivity, random non-empty slot selection.
fn test_dispenser_dropper_qc_and_slots() {
    var w = world::World {};
    make_flat_world(w);
    var cstore = container::Store {};

    let disp = state_id("minecraft:dispenser[facing=east,triggered=false]");
    let drop = state_id("minecraft:dropper[facing=east,triggered=false]");
    let rb = blocks::id_by_name("minecraft:redstone_block");
    assert(rb != blocks::AIR);

    // 1a. Quasi-connectivity: redstone_block at (10, 66, 2) powers (10, 65, 2), triggering dispenser at (10, 64, 2)
    world::set_block(w, 10, 64, 2, disp);
    assert(!redstone::is_qc_powered(w, 10, 64, 2));
    assert(!redstone::update_dispenser_or_dropper(w, 10, 64, 2));

    world::set_block(w, 10, 66, 2, rb);
    assert(redstone::is_qc_powered(w, 10, 64, 2));
    assert(redstone::update_dispenser_or_dropper(w, 10, 64, 2));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 2), "triggered"));

    // Re-updating while still powered must NOT re-trigger (strict rising edge)
    assert(!redstone::update_dispenser_or_dropper(w, 10, 64, 2));

    // Exact 4-tick scheduled delay: not due at ticks 1..3, due at tick 4
    for _ in 3 {
        world::tick(w);
        assert(!has_due_at(w, 10, 64, 2));
        w.due_redstone.clear();
    }
    world::tick(w);
    assert(has_due_at(w, 10, 64, 2));
    w.due_redstone.clear();

    // Falling edge clears triggered=false without scheduling
    world::set_block(w, 10, 66, 2, blocks::AIR);
    assert(!redstone::update_dispenser_or_dropper(w, 10, 64, 2));
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 64, 2), "triggered"));

    // 1b. Random non-empty slot selection (reservoir sampling over 9 slots)
    var inv = redstone::DispenserInventory {};
    var rng: u64 = 123456789;
    // Empty inventory -> -1 and fired=false
    assert(redstone::select_random_non_empty_slot(inv, rng) == -1);
    let empty_res = redstone::execute_dispenser_or_dropper_tick(w, cstore, 10, 64, 2, inv, rng);
    assert(!empty_res.fired && empty_res.slot == -1);

    // Populate slots 2, 5, 8 only; verify only those slots are ever picked and all 3 get hit
    let arrow = item::id_by_name("minecraft:arrow");
    let stone_item = item::id_by_name("minecraft:stone");
    let stick = item::id_by_name("minecraft:stick");
    assert(arrow != item::ITEM_AIR && stone_item != item::ITEM_AIR && stick != item::ITEM_AIR);
    inv.slots[2] = item::ItemStack { item_id: arrow, count: 64 };
    inv.slots[5] = item::ItemStack { item_id: stone_item, count: 64 };
    inv.slots[8] = item::ItemStack { item_id: stick, count: 64 };

    var hits: i32[9] = [0; 9];
    for _ in 90 {
        let s = redstone::select_random_non_empty_slot(inv, rng);
        assert(s == 2 || s == 5 || s == 8);
        hits[s]++;
    }
    assert(hits[2] > 0 && hits[5] > 0 && hits[8] > 0);
    assert(hits[0] == 0 && hits[1] == 0 && hits[3] == 0 && hits[4] == 0 && hits[6] == 0 && hits[7] == 0);

    // Dispenser tick ejects 1 item toward east (11, 64, 2) and decrements count
    let d_res = redstone::execute_dispenser_or_dropper_tick(w, cstore, 10, 64, 2, inv, rng);
    assert(d_res.fired && !d_res.is_dropper && !d_res.transferred_to_container);
    assert(d_res.target_x == 11 && d_res.target_y == 64 && d_res.target_z == 2);
    assert(inv.slots[d_res.slot].count == 63);

    // 1c. Dropper facing a chest transfers 1 item directly into the chest
    world::set_block(w, 20, 64, 2, drop);
    world::set_block(w, 21, 64, 2, blocks::CHEST);
    let cid = container::ensure_chest(cstore, 21, 64, 2);
    var dinv = redstone::DispenserInventory {};
    dinv.slots[4] = item::ItemStack { item_id: stone_item, count: 2 };
    let dr = redstone::execute_dispenser_or_dropper_tick(w, cstore, 20, 64, 2, dinv, rng);
    assert(dr.fired && dr.is_dropper && dr.transferred_to_container);
    assert(dinv.slots[4].count == 1);
    assert(cstore.chests[cid].slots[0].item_id == stone_item && cstore.chests[cid].slots[0].count == 1);
}

// 2. Hopper: redstone-lock when powered + 8-tick transfer cooldown.
fn test_hopper_redstone_lock_and_cooldown() {
    var w = world::World {};
    make_flat_world(w);
    var cstore = container::Store {};

    let hopper_down = state_id("minecraft:hopper[enabled=true,facing=down]");
    let rb = blocks::id_by_name("minecraft:redstone_block");
    let iron = item::id_by_name("minecraft:iron_ingot");
    assert(rb != blocks::AIR && iron != item::ITEM_AIR);

    world::set_block(w, 10, 66, 6, blocks::CHEST);
    world::set_block(w, 10, 65, 6, hopper_down);
    world::set_block(w, 10, 64, 6, blocks::CHEST);

    let src_cid = container::ensure_chest(cstore, 10, 66, 6);
    let dst_cid = container::ensure_chest(cstore, 10, 64, 6);
    cstore.chests[src_cid].slots[0] = item::ItemStack { item_id: iron, count: 5 };

    var h = container::HopperData { x: 10, y: 65, z: 6 };

    // Power hopper from side: locks hopper (`enabled=false`, `h.locked=true`), blocks all transfers
    world::set_block(w, 11, 65, 6, rb);
    let moved_locked = redstone::tick_hopper_with_redstone(w, cstore, 10, 65, 6, h);
    assert(moved_locked == 0);
    assert(h.locked);
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 65, 6), "enabled"));
    assert(cstore.chests[src_cid].slots[0].count == 5);

    // Unpower hopper: unlocks (`enabled=true`), pulls 1 item on tick 0, sets 8-tick cooldown
    world::set_block(w, 11, 65, 6, blocks::AIR);
    let moved0 = redstone::tick_hopper_with_redstone(w, cstore, 10, 65, 6, h);
    assert(moved0 == 1);
    assert(!h.locked);
    assert(redstone::get_prop_bool(world::get_block(w, 10, 65, 6), "enabled"));
    assert(h.cooldown_ticks == container::HOPPER_TRANSFER_COOLDOWN);
    assert(cstore.chests[src_cid].slots[0].count == 4);
    assert(redstone::comparator_hopper_signal(h) == 1);

    // Ticks 1..7: on cooldown, zero transfers
    for _ in 7 {
        assert(redstone::tick_hopper_with_redstone(w, cstore, 10, 65, 6, h) == 0);
    }
    // Tick 8: cooldown expires -> pushes 1 to dst chest AND pulls 1 from src chest (2 ops)
    let moved8 = redstone::tick_hopper_with_redstone(w, cstore, 10, 65, 6, h);
    assert(moved8 == 2);
    assert(cstore.chests[dst_cid].slots[0].count == 1);
    assert(cstore.chests[src_cid].slots[0].count == 3);
    assert(h.cooldown_ticks == container::HOPPER_TRANSFER_COOLDOWN);
}

// 3. Redstone Lamp: instant turn-on (0t), 4-tick turn-off delay, cancel if re-powered.
fn test_redstone_lamp_instant_on_and_4tick_off() {
    var w = world::World {};
    make_flat_world(w);
    let rb = blocks::id_by_name("minecraft:redstone_block");

    world::set_block(w, 10, 64, 10, blocks::REDSTONE_LAMP);
    world::set_block(w, 11, 64, 10, rb);

    // Instant ON (0 ticks)
    assert(redstone::update_redstone_lamp(w, 10, 64, 10));
    assert(world::get_block(w, 10, 64, 10) == blocks::REDSTONE_LAMP_LIT);

    // Unpower: lamp stays LIT immediately and schedules 4-tick turn-off
    world::set_block(w, 11, 64, 10, blocks::AIR);
    assert(!redstone::update_redstone_lamp(w, 10, 64, 10));
    assert(world::get_block(w, 10, 64, 10) == blocks::REDSTONE_LAMP_LIT);

    for _ in 3 {
        world::tick(w);
        assert(!has_due_at(w, 10, 64, 10));
        assert(world::get_block(w, 10, 64, 10) == blocks::REDSTONE_LAMP_LIT);
        w.due_redstone.clear();
    }
    world::tick(w);
    assert(has_due_at(w, 10, 64, 10));
    assert(redstone::tick_redstone_lamp(w, world::DIM_OVERWORLD, 10, 64, 10));
    assert(world::get_block(w, 10, 64, 10) == blocks::REDSTONE_LAMP);
    w.due_redstone.clear();

    // Re-powering before 4th tick keeps lamp LIT
    world::set_block(w, 11, 64, 10, rb);
    assert(redstone::update_redstone_lamp(w, 10, 64, 10));
    world::set_block(w, 11, 64, 10, blocks::AIR);
    let _ = redstone::update_redstone_lamp(w, 10, 64, 10);
    world::set_block(w, 11, 64, 10, rb);
    assert(!redstone::tick_redstone_lamp(w, world::DIM_OVERWORLD, 10, 64, 10));
    assert(world::get_block(w, 10, 64, 10) == blocks::REDSTONE_LAMP_LIT);
}

// 4. TNT ignition via redstone (80-tick fuse).
fn test_tnt_redstone_ignition() {
    var w = world::World {};
    make_flat_world(w);
    let rb = blocks::id_by_name("minecraft:redstone_block");

    world::set_block(w, 10, 64, 14, blocks::TNT);
    let no_ig = redstone::check_tnt_redstone_ignition(w, 10, 64, 14);
    assert(!no_ig.ignited);
    assert(world::get_block(w, 10, 64, 14) == blocks::TNT);

    world::set_block(w, 11, 64, 14, rb);
    let ig = redstone::check_tnt_redstone_ignition(w, 10, 64, 14);
    assert(ig.ignited);
    assert(ig.fuse_ticks == 80);
    assert(ig.x == 10 && ig.y == 64 && ig.z == 14);
    assert(world::get_block(w, 10, 64, 14) == blocks::AIR);

    // Also supports tnt[unstable=true]
    let tnt_unstable = state_id("minecraft:tnt[unstable=true]");
    world::set_block(w, 14, 64, 14, tnt_unstable);
    world::set_block(w, 15, 64, 14, rb);
    let ig2 = redstone::check_tnt_redstone_ignition(w, 14, 64, 14);
    assert(ig2.ignited && ig2.fuse_ticks == 80);
    assert(world::get_block(w, 14, 64, 14) == blocks::AIR);
}

// 5. Note Block: instrument lookup from block below + 25-pitch cycle (0..24) + redstone edge.
fn test_note_block_instrument_and_pitch() {
    var w = world::World {};
    make_flat_world(w);
    let nb = state_id("minecraft:note_block[instrument=harp,note=0,powered=false]");
    let gold = blocks::id_by_name("minecraft:gold_block");
    let rb = blocks::id_by_name("minecraft:redstone_block");
    assert(gold != blocks::AIR);

    assert(redstone::note_block_instrument_from_below(gold) == "bell");
    assert(redstone::note_block_instrument_from_below(blocks::STONE) == "basedrum");
    assert(redstone::note_block_instrument_from_below(blocks::OAK_PLANKS) == "bass");
    assert(redstone::note_block_instrument_from_below(blocks::SAND) == "snare");
    assert(redstone::note_block_instrument_from_below(blocks::GLASS) == "hat");
    assert(redstone::note_block_instrument_from_below(blocks::GLOWSTONE) == "pling");
    assert(redstone::note_block_instrument_from_below(blocks::AIR) == "harp");

    world::set_block(w, 10, 63, 18, gold);
    world::set_block(w, 10, 64, 18, nb);

    // Cycle through all 25 pitches (0 -> 1 -> ... -> 24 -> 0) and verify instrument synced to "bell"
    for i in 25 {
        assert(redstone::interact_block(w, 10, 64, 18));
        let expected_note = ((i + 1) % 25) as i32;
        let cur = world::get_block(w, 10, 64, 18);
        assert(redstone::get_prop_int(cur, "note", -1) == expected_note);
        var st: u8[>..] = [];
        blocks::append_canonical_state(cur, st);
        assert(redstone::has_sub(st, "instrument=bell"));
    }

    // Redstone rising edge plays when air is above
    world::set_block(w, 11, 64, 18, rb);
    let trig1 = redstone::update_note_block_redstone(w, 10, 64, 18);
    assert(trig1.played && trig1.note == 0 && trig1.instrument == "bell");

    // Staying powered does NOT replay
    let trig2 = redstone::update_note_block_redstone(w, 10, 64, 18);
    assert(!trig2.played);

    // Falling edge resets powered; placing solid block above suppresses playback on next rising edge
    world::set_block(w, 11, 64, 18, blocks::AIR);
    let _ = redstone::update_note_block_redstone(w, 10, 64, 18);
    world::set_block(w, 10, 65, 18, blocks::STONE);
    world::set_block(w, 11, 64, 18, rb);
    let trig_blocked = redstone::update_note_block_redstone(w, 10, 64, 18);
    assert(!trig_blocked.played);
}

// 6, 7, 8. Iron door/trapdoor redstone-only, wooden door/trapdoor/fence gate toggle, bell rising-edge ring.
fn test_doors_trapdoors_gates_and_bell() {
    var w = world::World {};
    make_flat_world(w);
    let rb = blocks::id_by_name("minecraft:redstone_block");

    let iron_lo = state_id("minecraft:iron_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let iron_hi = state_id("minecraft:iron_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    let iron_td = state_id("minecraft:iron_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    let oak_lo = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let oak_hi = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    let oak_td = state_id("minecraft:oak_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    let gate = state_id("minecraft:oak_fence_gate[facing=north,in_wall=false,open=false,powered=false]");
    let bell = state_id("minecraft:bell[attachment=floor,facing=north,powered=false]");

    // Iron door & trapdoor: hand click rejected, redstone opens & closes
    world::set_block(w, 10, 64, 22, iron_lo);
    world::set_block(w, 10, 65, 22, iron_hi);
    world::set_block(w, 12, 64, 22, iron_td);
    assert(!redstone::interact_block(w, 10, 64, 22));
    assert(!redstone::interact_block(w, 12, 64, 22));

    world::set_block(w, 11, 64, 22, rb);
    assert(redstone::update_openable_redstone(w, 10, 64, 22));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 22), "open"));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 65, 22), "open"));
    assert(redstone::update_openable_redstone(w, 12, 64, 22));
    assert(redstone::get_prop_bool(world::get_block(w, 12, 64, 22), "open"));

    world::set_block(w, 11, 64, 22, blocks::AIR);
    assert(redstone::update_openable_redstone(w, 10, 64, 22));
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 64, 22), "open"));
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 65, 22), "open"));
    assert(redstone::update_openable_redstone(w, 12, 64, 22));
    assert(!redstone::get_prop_bool(world::get_block(w, 12, 64, 22), "open"));

    // Wooden door, trapdoor & fence gate: manual toggle preserved across non-edge update, overridden on edge
    world::set_block(w, 20, 64, 22, oak_lo);
    world::set_block(w, 20, 65, 22, oak_hi);
    world::set_block(w, 22, 64, 22, oak_td);
    world::set_block(w, 24, 64, 22, gate);

    assert(redstone::interact_block(w, 20, 64, 22));
    assert(redstone::get_prop_bool(world::get_block(w, 20, 64, 22), "open"));
    assert(redstone::get_prop_bool(world::get_block(w, 20, 65, 22), "open"));
    assert(!redstone::update_openable_redstone(w, 20, 64, 22)); // no redstone edge -> stays open
    assert(redstone::get_prop_bool(world::get_block(w, 20, 64, 22), "open"));

    world::set_block(w, 23, 64, 22, rb);
    assert(redstone::update_openable_redstone(w, 22, 64, 22));
    assert(redstone::update_openable_redstone(w, 24, 64, 22));
    assert(redstone::get_prop_bool(world::get_block(w, 22, 64, 22), "open"));
    assert(redstone::get_prop_bool(world::get_block(w, 24, 64, 22), "open"));

    // Bell: rings strictly on rising edge, silent while held or on falling edge
    world::set_block(w, 30, 64, 22, bell);
    assert(!redstone::update_bell_redstone(w, 30, 64, 22));
    world::set_block(w, 31, 64, 22, rb);
    assert(redstone::update_bell_redstone(w, 30, 64, 22));
    assert(redstone::get_prop_bool(world::get_block(w, 30, 64, 22), "powered"));
    assert(!redstone::update_bell_redstone(w, 30, 64, 22)); // held high -> no ring
    world::set_block(w, 31, 64, 22, blocks::AIR);
    assert(!redstone::update_bell_redstone(w, 30, 64, 22)); // falling edge -> no ring
    assert(!redstone::get_prop_bool(world::get_block(w, 30, 64, 22), "powered"));
}

// 9. Copper Bulb: toggle on rising edge + comparator signal 15 when lit (0 when unlit).
fn test_copper_bulb_toggle_and_comparator() {
    var w = world::World {};
    make_flat_world(w);
    var cstore = container::Store {};

    let bulb = state_id("minecraft:copper_bulb[lit=false,powered=false]");
    let waxed_ox_bulb = state_id("minecraft:waxed_oxidized_copper_bulb[lit=false,powered=false]");
    let comp = state_id("minecraft:comparator[facing=west,mode=compare,powered=false]");
    let rb = blocks::id_by_name("minecraft:redstone_block");

    assert(redstone::is_copper_bulb(bulb));
    assert(redstone::is_copper_bulb(waxed_ox_bulb));
    assert(redstone::copper_bulb_comparator_signal(bulb) == 0);

    // Solid support floor for comparator & wire
    for x in 9..13 {
        world::set_block(w, x as i32, 63, 26, blocks::STONE);
    }
    world::set_block(w, 10, 64, 26, bulb);
    world::set_block(w, 11, 64, 26, comp);
    world::set_block(w, 12, 64, 26, blocks::REDSTONE_WIRE);

    // Initially unlit -> comparator outputs 0
    assert(redstone::update_comparator_with_containers(w, cstore, 11, 64, 26) == 0);

    // Rising edge #1: lit toggles false -> true, comparator outputs 15
    world::set_block(w, 9, 64, 26, rb);
    assert(redstone::update_copper_bulb(w, 10, 64, 26));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 26), "lit"));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 26), "powered"));
    assert(redstone::copper_bulb_comparator_signal(world::get_block(w, 10, 64, 26)) == 15);
    assert(redstone::update_comparator_with_containers(w, cstore, 11, 64, 26) == 15);
    assert(redstone::wire_power_of(world::get_block(w, 12, 64, 26)) == 15);

    // Falling edge #1: powered becomes false, lit STAYS true, comparator stays 15
    world::set_block(w, 9, 64, 26, blocks::AIR);
    assert(redstone::update_copper_bulb(w, 10, 64, 26));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 26), "lit"));
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 64, 26), "powered"));
    assert(redstone::update_comparator_with_containers(w, cstore, 11, 64, 26) == 15);

    // Rising edge #2: lit toggles true -> false, comparator drops to 0
    world::set_block(w, 9, 64, 26, rb);
    assert(redstone::update_copper_bulb(w, 10, 64, 26));
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 64, 26), "lit"));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 26), "powered"));
    assert(redstone::copper_bulb_comparator_signal(world::get_block(w, 10, 64, 26)) == 0);
    assert(redstone::update_comparator_with_containers(w, cstore, 11, 64, 26) == 0);
}

// 10. Integration: propagate_from + tick_scheduled + interact_block wiring for BP9/BP10/BP11 ICRs.
fn test_propagate_ticks_and_interact_wiring() {
    var w = world::World {};
    make_flat_world(w);
    let rb = blocks::id_by_name("minecraft:redstone_block");

    // 10a. Lamp 4-tick turn-off via propagate_from + tick_scheduled
    world::set_block(w, 10, 64, 40, blocks::REDSTONE_LAMP);
    world::set_block(w, 11, 64, 40, rb);
    let _ = redstone::propagate_from(w, 11, 64, 40);
    assert(world::get_block(w, 10, 64, 40) == blocks::REDSTONE_LAMP_LIT);
    world::set_block(w, 11, 64, 40, blocks::AIR);
    let _ = redstone::propagate_from(w, 11, 64, 40);
    for _ in 3 {
        world::tick(w);
        let _ = redstone::tick_scheduled(w);
        assert(world::get_block(w, 10, 64, 40) == blocks::REDSTONE_LAMP_LIT);
    }
    world::tick(w);
    let _ = redstone::tick_scheduled(w);
    assert(world::get_block(w, 10, 64, 40) == blocks::REDSTONE_LAMP);

    // 10b. Dispenser, copper bulb, hopper lock, note block via propagate_from + tick_scheduled
    let disp = state_id("minecraft:dispenser[facing=east,triggered=false]");
    let bulb = state_id("minecraft:copper_bulb[lit=false,powered=false]");
    let hopper = state_id("minecraft:hopper[enabled=true,facing=down]");
    let nb = state_id("minecraft:note_block[instrument=harp,note=0,powered=false]");

    world::set_block(w, 10, 64, 44, disp);
    world::set_block(w, 11, 64, 44, rb);
    let _ = redstone::propagate_from(w, 11, 64, 44);
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 44), "triggered"));
    for _ in 4 {
        world::tick(w);
        let _ = redstone::tick_scheduled(w);
    }
    world::set_block(w, 11, 64, 44, blocks::AIR);
    let _ = redstone::propagate_from(w, 11, 64, 44);
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 64, 44), "triggered"));

    world::set_block(w, 10, 64, 48, bulb);
    world::set_block(w, 11, 64, 48, rb);
    let _ = redstone::propagate_from(w, 11, 64, 48);
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 48), "lit"));
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 48), "powered"));
    world::set_block(w, 11, 64, 48, blocks::AIR);
    let _ = redstone::propagate_from(w, 11, 64, 48);
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 48), "lit"));
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 64, 48), "powered"));

    world::set_block(w, 10, 64, 52, hopper);
    world::set_block(w, 11, 64, 52, rb);
    let _ = redstone::propagate_from(w, 11, 64, 52);
    assert(!redstone::get_prop_bool(world::get_block(w, 10, 64, 52), "enabled"));
    world::set_block(w, 11, 64, 52, blocks::AIR);
    let _ = redstone::propagate_from(w, 11, 64, 52);
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 52), "enabled"));

    world::set_block(w, 10, 64, 56, nb);
    world::set_block(w, 11, 64, 56, rb);
    let _ = redstone::propagate_from(w, 11, 64, 56);
    assert(redstone::get_prop_bool(world::get_block(w, 10, 64, 56), "powered"));
    var nbst: u8[>..] = [];
    blocks::append_canonical_state(world::get_block(w, 10, 64, 56), nbst);
    assert(redstone::has_sub(nbst, "instrument=harp"));

    // Changing the block directly below an existing note block updates its instrument without clicking
    let gold = blocks::id_by_name("minecraft:gold_block");
    world::set_block(w, 10, 63, 56, gold);
    let _ = redstone::propagate_from(w, 10, 63, 56);
    var nbst2: u8[>..] = [];
    blocks::append_canonical_state(world::get_block(w, 10, 64, 56), nbst2);
    assert(redstone::has_sub(nbst2, "instrument=bell"));

    // 10c. BP9/BP10 ICRs: transparent diode blocks downward wire propagation, unsupported comparator breaks,
    //      target block resets via tick_scheduled, daylight detector toggles & propagates via interact_block
    world::set_block(w, 20, 63, 40, blocks::STONE);
    world::set_block(w, 21, 63, 40, blocks::GLASS);
    world::set_block(w, 22, 62, 40, blocks::STONE);
    world::set_block(w, 20, 64, 40, rb);
    world::set_block(w, 21, 64, 40, blocks::REDSTONE_WIRE);
    world::set_block(w, 22, 63, 40, blocks::REDSTONE_WIRE);
    let _ = redstone::propagate_from(w, 20, 64, 40);
    assert(redstone::wire_power_of(world::get_block(w, 21, 64, 40)) == 15);
    assert(redstone::wire_power_of(world::get_block(w, 22, 63, 40)) == 0);

    let comp = state_id("minecraft:comparator[facing=west,mode=compare,powered=false]");
    world::set_block(w, 20, 64, 44, comp);
    world::set_block(w, 21, 64, 44, rb);
    let _ = redstone::propagate_from(w, 21, 64, 44);
    assert(world::get_block(w, 20, 64, 44) == blocks::AIR);

    let target = state_id("minecraft:target[power=0]");
    world::set_block(w, 20, 64, 48, target);
    world::set_block(w, 21, 64, 48, blocks::REDSTONE_LAMP);
    assert(redstone::trigger_target_block(w, world::DIM_OVERWORLD, 20, 64, 48, 15, false));
    let _ = redstone::propagate_from(w, 20, 64, 48);
    assert(world::get_block(w, 21, 64, 48) == blocks::REDSTONE_LAMP_LIT);
    for _ in 8 {
        world::tick(w);
        let _ = redstone::tick_scheduled(w);
    }
    assert(redstone::get_prop_int(world::get_block(w, 20, 64, 48), "power", -1) == 0);

    let dd = state_id("minecraft:daylight_detector[inverted=false,power=0]");
    world::set_block(w, 20, 64, 52, dd);
    assert(redstone::interact_block(w, 20, 64, 52));
    assert(redstone::get_prop_bool(world::get_block(w, 20, 64, 52), "inverted"));
}

// 11. Persistent Store-Backed HopperData & DispenserData drivers & LWC3 round-trip (ICR-BP11-04).
fn test_persistent_hopper_and_dispenser_store() {
    var w = world::World {};
    make_flat_world(w);
    var cstore = container::Store {};

    let hopper_down = state_id("minecraft:hopper[enabled=true,facing=down]");
    let disp_east = state_id("minecraft:dispenser[facing=east,triggered=false]");
    let drop_east = state_id("minecraft:dropper[facing=east,triggered=false]");
    let rb = blocks::id_by_name("minecraft:redstone_block");
    let iron = item::id_by_name("minecraft:iron_ingot");
    let arrow = item::id_by_name("minecraft:arrow");
    assert(rb != blocks::AIR && iron != item::ITEM_AIR && arrow != item::ITEM_AIR);

    // Persistent hopper between source chest (30,66,6) and dest chest (30,64,6)
    world::set_block(w, 30, 66, 6, blocks::CHEST);
    world::set_block(w, 30, 65, 6, hopper_down);
    world::set_block(w, 30, 64, 6, blocks::CHEST);
    let src_cid = container::ensure_chest(cstore, 30, 66, 6);
    let dst_cid = container::ensure_chest(cstore, 30, 64, 6);
    let hidx = container::ensure_hopper(cstore, 30, 65, 6);
    cstore.chests[src_cid].slots[0] = item::ItemStack { item_id: iron, count: 4 };
    cstore.dirty = false;

    // Power hopper: sync_hopper_store_lock updates both blockstate and persistent HopperData.locked
    world::set_block(w, 31, 65, 6, rb);
    assert(redstone::sync_hopper_store_lock(w, cstore, 30, 65, 6));
    assert(cstore.hoppers[hidx].locked && cstore.dirty);
    assert(!redstone::get_prop_bool(world::get_block(w, 30, 65, 6), "enabled"));
    assert(redstone::tick_all_hoppers_with_redstone(w, cstore) == 0);
    assert(redstone::comparator_store_hopper_signal(cstore, 30, 65, 6) == 0);

    // Unpower hopper: tick_all_hoppers_with_redstone pulls 1 item and updates comparator signal
    world::set_block(w, 31, 65, 6, blocks::AIR);
    assert(redstone::tick_all_hoppers_with_redstone(w, cstore) == 1);
    assert(!cstore.hoppers[hidx].locked);
    assert(cstore.hoppers[hidx].cooldown_ticks == container::HOPPER_TRANSFER_COOLDOWN);
    assert(redstone::comparator_store_hopper_signal(cstore, 30, 65, 6) == 1);
    for _ in 7 {
        assert(redstone::tick_all_hoppers_with_redstone(w, cstore) == 0);
    }
    assert(redstone::tick_all_hoppers_with_redstone(w, cstore) == 2);
    assert(cstore.chests[dst_cid].slots[0].count == 1);

    // Persistent dispenser & dropper drivers
    world::set_block(w, 34, 64, 6, disp_east);
    let didx = container::ensure_dispenser(cstore, 34, 64, 6, false);
    assert(container::dispenser_insert_stack(cstore, didx, item::ItemStack { item_id: arrow, count: 3 }) == 0);
    assert(redstone::comparator_store_dispenser_signal(cstore, 34, 64, 6) == 1);
    var rng: u64 = 987654321;
    cstore.dirty = false;
    let dres = redstone::execute_persistent_dispenser_or_dropper_tick(w, cstore, 34, 64, 6, rng);
    assert(dres.fired && !dres.is_dropper && dres.item_id == arrow && cstore.dirty);
    assert(container::dispenser_get_slot(cstore, didx, dres.slot).count == 2);

    // Persistent dropper facing chest transfers item directly into chest & marks dirty
    world::set_block(w, 38, 64, 6, drop_east);
    world::set_block(w, 39, 64, 6, blocks::CHEST);
    let drop_cid = container::ensure_chest(cstore, 39, 64, 6);
    let drop_idx = container::ensure_dispenser(cstore, 38, 64, 6, true);
    assert(container::dispenser_set_slot(cstore, drop_idx, 0, item::ItemStack { item_id: iron, count: 2 }));
    cstore.dirty = false;
    let dr = redstone::execute_persistent_dispenser_or_dropper_tick(w, cstore, 38, 64, 6, rng);
    assert(dr.fired && dr.is_dropper && dr.transferred_to_container && cstore.dirty);
    assert(container::dispenser_get_slot(cstore, drop_idx, 0).count == 1);
    assert(cstore.chests[drop_cid].slots[0].item_id == iron && cstore.chests[drop_cid].slots[0].count == 1);

    // LWC3 encode/decode preserves persistent hopper & dispenser state across reload
    var buf: u8[>..] = [];
    container::encode_lwc3(cstore, buf);
    var reloaded = container::Store {};
    assert(container::decode_lwc(buf, reloaded));
    let rh = container::find_hopper(reloaded, 30, 65, 6);
    let rd = container::find_dispenser(reloaded, 34, 64, 6);
    assert(rh >= 0 && rd >= 0);
    assert(reloaded.hoppers[rh].cooldown_ticks == container::HOPPER_TRANSFER_COOLDOWN);
    assert(container::dispenser_get_slot(reloaded, rd, 0).count == 2);
}

// 12. Redstone propagation `is_tnt(blk)` ignition for both unstable=false & unstable=true (ICR-BP11-05).
fn test_propagate_collect_is_tnt_variants() {
    var w = world::World {};
    make_flat_world(w);
    let rb = blocks::id_by_name("minecraft:redstone_block");
    let tnt_unstable = state_id("minecraft:tnt[unstable=true]");

    // Solid support floor for wires
    for x in 30..36 {
        world::set_block(w, x as i32, 63, 60, blocks::STONE);
    }
    world::set_block(w, 30, 64, 60, rb);
    world::set_block(w, 31, 64, 60, blocks::REDSTONE_WIRE);
    world::set_block(w, 32, 64, 60, blocks::TNT);
    world::set_block(w, 31, 64, 61, tnt_unstable);
    // Unpowered TNT far away must NOT be collected
    world::set_block(w, 35, 64, 60, tnt_unstable);

    var chg:      redstone::ChangedBlock[>..] = [];
    var tnt_hits: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_collect(w, 30, 64, 60, chg, tnt_hits);
    assert(tnt_hits.len == 2);
    var hit_std = false;
    var hit_uns = false;
    for t in tnt_hits {
        if t.x == 32 && t.y == 64 && t.z == 60 && t.state == blocks::TNT { hit_std = true; }
        if t.x == 31 && t.y == 64 && t.z == 61 && t.state == tnt_unstable { hit_uns = true; }
    }
    assert(hit_std && hit_uns);

    // Region propagation deduplicates TNT hits across overlapping seeds
    var r_chg: redstone::ChangedBlock[>..] = [];
    var r_tnt: redstone::ChangedBlock[>..] = [];
    let _ = redstone::propagate_region_collect(w, 30, 64, 60, 35, 64, 61, r_chg, r_tnt);
    assert(r_tnt.len == 2);
}

fn main() {
    print("=== BP11 Redstone Devices & Container I/O Tests ===");
    test_dispenser_dropper_qc_and_slots();
    test_hopper_redstone_lock_and_cooldown();
    test_redstone_lamp_instant_on_and_4tick_off();
    test_tnt_redstone_ignition();
    test_note_block_instrument_and_pitch();
    test_doors_trapdoors_gates_and_bell();
    test_copper_bulb_toggle_and_comparator();
    test_propagate_ticks_and_interact_wiring();
    test_persistent_hopper_and_dispenser_store();
    test_propagate_collect_is_tnt_variants();
    print("=== BP11 TESTS PASSED ===");
}
