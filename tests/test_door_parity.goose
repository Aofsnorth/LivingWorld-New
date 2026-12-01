// Deterministic parity tests for Vanilla 26.3 door, trapdoor, and fence gate mechanics:
//   - Two-block wooden/copper door hand toggling and lower/upper half synchronization
//   - Iron door & iron trapdoor hand-click rejection and redstone power sync (lower or upper half)
//   - Trapdoor & fence gate manual toggle and redstone power override
//   - Two-block door support-break cascade (lower break, upper break, floor break)
//   - Button-driven door pulse timing (stone button 20 ticks)
namespace test_door_parity;

import std;
import lw.core.config;
import lw.gameplay.blocks;
import lw.world.world;
import lw.world.redstone;
import lw.world.crack;
import lw.entity.sound;
import lw.protocol.java_packets;
import lw.protocol.bedrock_packets;

fn init_door_world(w: world::World&, seed: i64) {
    var cfg = config::WorldConfig {};
    cfg.world_type = "superflat";
    cfg.persistence = false;
    world::init(w, cfg, seed);
    redstone::reset_runtime_state();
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

fn advance_redstone_ticks(w: world::World&, n: i32) {
    for _ in n {
        world::tick(w);
        let _ = redstone::tick_scheduled(w);
    }
}

fn test_wooden_door_hand_toggle_and_half_sync() {
    var w = world::World {};
    init_door_world(w, 1001);
    place_floor(w, 8, 16, 4, 8, 14);

    let oak_lo_closed = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let oak_hi_closed = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    let oak_lo_open = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=true,powered=false]");
    let oak_hi_open = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=true,powered=false]");

    world::set_block(w, 10, 5, 10, oak_lo_closed);
    world::set_block(w, 10, 6, 10, oak_hi_closed);

    // Right-clicking lower half opens both halves and preserves facing/hinge.
    assert(redstone::interact_block(w, 10, 5, 10));
    assert(world::get_block(w, 10, 5, 10) == oak_lo_open);
    assert(world::get_block(w, 10, 6, 10) == oak_hi_open);

    // Right-clicking upper half closes both halves.
    assert(redstone::interact_block(w, 10, 6, 10));
    assert(world::get_block(w, 10, 5, 10) == oak_lo_closed);
    assert(world::get_block(w, 10, 6, 10) == oak_hi_closed);

    // Copper door (right hinge, east facing) also supports manual toggling & half sync.
    let cop_lo_closed = state_id("minecraft:copper_door[facing=east,half=lower,hinge=right,open=false,powered=false]");
    let cop_hi_closed = state_id("minecraft:copper_door[facing=east,half=upper,hinge=right,open=false,powered=false]");
    let cop_lo_open = state_id("minecraft:copper_door[facing=east,half=lower,hinge=right,open=true,powered=false]");
    let cop_hi_open = state_id("minecraft:copper_door[facing=east,half=upper,hinge=right,open=true,powered=false]");

    world::set_block(w, 12, 5, 10, cop_lo_closed);
    world::set_block(w, 12, 6, 10, cop_hi_closed);
    assert(redstone::interact_block(w, 12, 6, 10));
    assert(world::get_block(w, 12, 5, 10) == cop_lo_open);
    assert(world::get_block(w, 12, 6, 10) == cop_hi_open);
}

fn test_iron_door_redstone_only_and_half_power_sync() {
    var w = world::World {};
    init_door_world(w, 1002);
    place_floor(w, 8, 20, 4, 8, 14);

    let iron_lo_off = state_id("minecraft:iron_door[facing=south,half=lower,hinge=left,open=false,powered=false]");
    let iron_hi_off = state_id("minecraft:iron_door[facing=south,half=upper,hinge=left,open=false,powered=false]");
    let iron_lo_on = state_id("minecraft:iron_door[facing=south,half=lower,hinge=left,open=true,powered=true]");
    let iron_hi_on = state_id("minecraft:iron_door[facing=south,half=upper,hinge=left,open=true,powered=true]");
    let lever_off = state_id("minecraft:lever[face=floor,facing=north,powered=false]");

    world::set_block(w, 14, 5, 10, iron_lo_off);
    world::set_block(w, 14, 6, 10, iron_hi_off);
    world::set_block(w, 13, 5, 10, lever_off);

    // Direct player clicks on either half of an iron door must be rejected.
    assert(!redstone::interact_block(w, 14, 5, 10));
    assert(!redstone::interact_block(w, 14, 6, 10));
    assert(world::get_block(w, 14, 5, 10) == iron_lo_off);
    assert(world::get_block(w, 14, 6, 10) == iron_hi_off);

    // Flipping adjacent lever powers and opens both halves.
    assert(redstone::interact_block(w, 13, 5, 10));
    assert(world::get_block(w, 14, 5, 10) == iron_lo_on);
    assert(world::get_block(w, 14, 6, 10) == iron_hi_on);

    // Turning lever off depowers and closes both halves.
    assert(redstone::interact_block(w, 13, 5, 10));
    assert(world::get_block(w, 14, 5, 10) == iron_lo_off);
    assert(world::get_block(w, 14, 6, 10) == iron_hi_off);

    // Powering ONLY the upper half (via stone block + wall lever at y=6) also opens both halves.
    world::set_block(w, 17, 5, 10, iron_lo_off);
    world::set_block(w, 17, 6, 10, iron_hi_off);
    world::set_block(w, 16, 5, 10, blocks::STONE);
    world::set_block(w, 16, 6, 10, lever_off);

    assert(redstone::interact_block(w, 16, 6, 10));
    assert(world::get_block(w, 17, 5, 10) == iron_lo_on);
    assert(world::get_block(w, 17, 6, 10) == iron_hi_on);

    assert(redstone::interact_block(w, 16, 6, 10));
    assert(world::get_block(w, 17, 5, 10) == iron_lo_off);
    assert(world::get_block(w, 17, 6, 10) == iron_hi_off);
}

fn test_trapdoor_and_fence_gate_parity() {
    var w = world::World {};
    init_door_world(w, 1003);
    place_floor(w, 8, 20, 4, 8, 14);

    let oak_td_closed = state_id("minecraft:oak_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    let oak_td_open = state_id("minecraft:oak_trapdoor[facing=north,half=bottom,open=true,powered=false,waterlogged=false]");
    let iron_td_off = state_id("minecraft:iron_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    let iron_td_on = state_id("minecraft:iron_trapdoor[facing=north,half=bottom,open=true,powered=true,waterlogged=false]");
    let gate_closed = state_id("minecraft:oak_fence_gate[facing=north,in_wall=false,open=false,powered=false]");
    let gate_open = state_id("minecraft:oak_fence_gate[facing=north,in_wall=false,open=true,powered=false]");
    let gate_on = state_id("minecraft:oak_fence_gate[facing=north,in_wall=false,open=true,powered=true]");
    let lever_off = state_id("minecraft:lever[face=floor,facing=north,powered=false]");

    // Wooden trapdoor & fence gate can be toggled by hand.
    world::set_block(w, 10, 5, 10, oak_td_closed);
    assert(redstone::interact_block(w, 10, 5, 10));
    assert(world::get_block(w, 10, 5, 10) == oak_td_open);
    assert(redstone::interact_block(w, 10, 5, 10));
    assert(world::get_block(w, 10, 5, 10) == oak_td_closed);

    world::set_block(w, 12, 5, 10, gate_closed);
    assert(redstone::interact_block(w, 12, 5, 10));
    assert(world::get_block(w, 12, 5, 10) == gate_open);
    assert(redstone::interact_block(w, 12, 5, 10));
    assert(world::get_block(w, 12, 5, 10) == gate_closed);

    // Iron trapdoor rejects hand click, responds to redstone alongside fence gate.
    world::set_block(w, 15, 5, 10, lever_off);
    world::set_block(w, 16, 5, 10, iron_td_off);
    world::set_block(w, 14, 5, 10, gate_closed);
    assert(!redstone::interact_block(w, 16, 5, 10));
    assert(world::get_block(w, 16, 5, 10) == iron_td_off);

    assert(redstone::interact_block(w, 15, 5, 10));
    assert(world::get_block(w, 16, 5, 10) == iron_td_on);
    assert(world::get_block(w, 14, 5, 10) == gate_on);

    assert(redstone::interact_block(w, 15, 5, 10));
    assert(world::get_block(w, 16, 5, 10) == iron_td_off);
    assert(world::get_block(w, 14, 5, 10) == gate_closed);
}

fn test_door_support_break_cascade() {
    var w = world::World {};
    init_door_world(w, 1004);
    place_floor(w, 8, 28, 4, 8, 14);

    let oak_lo = state_id("minecraft:oak_door[facing=west,half=lower,hinge=left,open=false,powered=false]");
    let oak_hi = state_id("minecraft:oak_door[facing=west,half=upper,hinge=left,open=false,powered=false]");

    // Case A: Breaking lower half cascades to upper half with drop_loot=false (no duplicate drop).
    world::set_block(w, 20, 5, 10, oak_lo);
    world::set_block(w, 20, 6, 10, oak_hi);
    world::set_block(w, 20, 5, 10, blocks::AIR);
    var popped_a: crack::PoppedBlock[>..] = [];
    let count_a = crack::cascade_support_break_collect(w, 20, 5, 10, popped_a);
    assert(count_a == 1);
    assert(world::get_block(w, 20, 6, 10) == blocks::AIR);
    assert(popped_a[0].x == 20 && popped_a[0].y == 6 && popped_a[0].z == 10);
    assert(!popped_a[0].drop_loot);

    // Case B: Breaking upper half cascades to lower half with drop_loot=false.
    world::set_block(w, 22, 5, 10, oak_lo);
    world::set_block(w, 22, 6, 10, oak_hi);
    world::set_block(w, 22, 6, 10, blocks::AIR);
    var popped_b: crack::PoppedBlock[>..] = [];
    let count_b = crack::cascade_support_break_collect(w, 22, 6, 10, popped_b);
    assert(count_b == 1);
    assert(world::get_block(w, 22, 5, 10) == blocks::AIR);
    assert(popped_b[0].x == 22 && popped_b[0].y == 5 && popped_b[0].z == 10);
    assert(!popped_b[0].drop_loot);

    // Case C: Breaking supporting floor beneath lower half drops lower (drop_loot=true)
    // and cascades to upper (drop_loot=false), clearing both blocks.
    world::set_block(w, 24, 5, 10, oak_lo);
    world::set_block(w, 24, 6, 10, oak_hi);
    world::set_block(w, 24, 4, 10, blocks::AIR);
    var popped_c: crack::PoppedBlock[>..] = [];
    let count_c = crack::cascade_support_break_collect(w, 24, 4, 10, popped_c);
    assert(count_c == 2);
    assert(world::get_block(w, 24, 5, 10) == blocks::AIR);
    assert(world::get_block(w, 24, 6, 10) == blocks::AIR);
    var saw_lower_drop = false;
    var saw_upper_nodrop = false;
    for i in popped_c.len {
        if popped_c[i].y == 5 && popped_c[i].drop_loot { saw_lower_drop = true; }
        if popped_c[i].y == 6 && !popped_c[i].drop_loot { saw_upper_nodrop = true; }
    }
    assert(saw_lower_drop);
    assert(saw_upper_nodrop);
}

fn test_stone_button_door_pulse() {
    var w = world::World {};
    init_door_world(w, 1005);
    place_floor(w, 8, 16, 4, 8, 14);

    let oak_lo_off = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let oak_hi_off = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    let oak_lo_on = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=true,powered=true]");
    let oak_hi_on = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=true,powered=true]");
    let btn_off = state_id("minecraft:stone_button[face=floor,facing=north,powered=false]");

    world::set_block(w, 11, 5, 10, oak_lo_off);
    world::set_block(w, 11, 6, 10, oak_hi_off);
    world::set_block(w, 10, 5, 10, btn_off);

    // Pressing stone button opens both halves immediately for 20 ticks.
    assert(redstone::interact_block(w, 10, 5, 10));
    assert(world::get_block(w, 11, 5, 10) == oak_lo_on);
    assert(world::get_block(w, 11, 6, 10) == oak_hi_on);

    // Still open after 19 ticks.
    advance_redstone_ticks(w, 19);
    assert(world::get_block(w, 11, 5, 10) == oak_lo_on);
    assert(world::get_block(w, 11, 6, 10) == oak_hi_on);

    // Closes cleanly on tick 20.
    advance_redstone_ticks(w, 1);
    assert(world::get_block(w, 11, 5, 10) == oak_lo_off);
    assert(world::get_block(w, 11, 6, 10) == oak_hi_off);
}

fn str_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if hay.len < needle.len { return false; }
    var i = 0;
    while i + needle.len <= hay.len {
        var matched = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
        i++;
    }
    return false;
}

fn replace_sub(hay: const u8[:], from: const u8[:], to: const u8[:], out: u8[>..]&) -> bool {
    if from.len == 0 || hay.len < from.len { return false; }
    var i = 0;
    while i + from.len <= hay.len {
        var matched = true;
        for j in from.len {
            if hay[i + j] != from[j] {
                matched = false;
                break;
            }
        }
        if matched {
            for k in i { out.push(hay[k]); }
            for k in to.len { out.push(to[k]); }
            var tail = i + from.len;
            while tail < hay.len {
                out.push(hay[tail]);
                tail++;
            }
            return true;
        }
        i++;
    }
    return false;
}

fn verify_door_placement(door_name: const u8[:], yaw: f32, expected_facing: const u8[:]) {
    let sid = blocks::resolve_placement_state(door_name, yaw, 0.0, 1, 0.5, 0.5, 0.5);
    assert(sid != 0);

    var state_str: u8[>..] = [];
    blocks::append_canonical_state(sid, state_str);
    assert(str_contains(state_str, "half=lower"));
    assert(str_contains(state_str, expected_facing));

    // Replacing half=lower -> half=upper must resolve cleanly via id_by_state_str.
    var upper_str: u8[>..] = [];
    assert(replace_sub(state_str, "half=lower", "half=upper", upper_str));
    let upper_id = blocks::id_by_state_str(upper_str);
    assert(upper_id >= 0);

    var upper_canon: u8[>..] = [];
    blocks::append_canonical_state(upper_id as u16, upper_canon);
    assert(str_contains(upper_canon, "half=upper"));
    assert(str_contains(upper_canon, expected_facing));
}

fn test_door_placement_state_parity() {
    verify_door_placement("minecraft:oak_door", 0.0, "facing=south");
    verify_door_placement("minecraft:oak_door", 180.0, "facing=north");
    verify_door_placement("minecraft:iron_door", 0.0, "facing=south");
    verify_door_placement("minecraft:iron_door", 180.0, "facing=north");
    verify_door_placement("minecraft:copper_door", 0.0, "facing=south");
    verify_door_placement("minecraft:copper_door", 180.0, "facing=north");
}

fn test_hand_toggle_survives_redstone_propagate() {
    var w = world::World {};
    init_door_world(w, 1006);
    place_floor(w, 8, 22, 4, 8, 14);

    let oak_lo_closed = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]");
    let oak_hi_closed = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=false,powered=false]");
    let oak_lo_open = state_id("minecraft:oak_door[facing=north,half=lower,hinge=left,open=true,powered=false]");
    let oak_hi_open = state_id("minecraft:oak_door[facing=north,half=upper,hinge=left,open=true,powered=false]");
    let td_closed = state_id("minecraft:copper_trapdoor[facing=north,half=bottom,open=false,powered=false,waterlogged=false]");
    let td_open = state_id("minecraft:copper_trapdoor[facing=north,half=bottom,open=true,powered=false,waterlogged=false]");
    let gate_closed = state_id("minecraft:cherry_fence_gate[facing=north,in_wall=false,open=false,powered=false]");
    let gate_open = state_id("minecraft:cherry_fence_gate[facing=north,in_wall=false,open=true,powered=false]");

    world::set_block(w, 10, 5, 10, oak_lo_closed);
    world::set_block(w, 10, 6, 10, oak_hi_closed);
    world::set_block(w, 13, 5, 10, td_closed);
    world::set_block(w, 16, 5, 10, gate_closed);

    // Live Java/Bedrock interact sequence: interact_block followed immediately by propagate_collect.
    var changed:  redstone::ChangedBlock[>..] = [];
    var tnt_hits: redstone::ChangedBlock[>..] = [];
    assert(redstone::interact_block(w, 10, 5, 10));
    let _ = redstone::propagate_collect(w, 10, 5, 10, changed, tnt_hits);
    assert(world::get_block(w, 10, 5, 10) == oak_lo_open);
    assert(world::get_block(w, 10, 6, 10) == oak_hi_open);

    changed.clear();
    tnt_hits.clear();
    assert(redstone::interact_block(w, 13, 5, 10));
    let _ = redstone::propagate_collect(w, 13, 5, 10, changed, tnt_hits);
    assert(world::get_block(w, 13, 5, 10) == td_open);

    changed.clear();
    tnt_hits.clear();
    assert(redstone::interact_block(w, 16, 5, 10));
    let _ = redstone::propagate_collect(w, 16, 5, 10, changed, tnt_hits);
    assert(world::get_block(w, 16, 5, 10) == gate_open);
}

fn test_door_trapdoor_gate_sounds() {
    assert(sound::door_toggle_sound("minecraft:oak_door", true) == "minecraft:block.wooden_door.open");
    assert(sound::door_toggle_sound("minecraft:oak_door", false) == "minecraft:block.wooden_door.close");
    assert(sound::door_toggle_sound("minecraft:bamboo_door", true) == "minecraft:block.bamboo_wood_door.open");
    assert(sound::door_toggle_sound("minecraft:cherry_door", false) == "minecraft:block.cherry_wood_door.close");
    assert(sound::door_toggle_sound("minecraft:crimson_door", true) == "minecraft:block.nether_wood_door.open");
    assert(sound::door_toggle_sound("minecraft:waxed_oxidized_copper_door", true) == "minecraft:block.copper_door.open");
    assert(sound::door_toggle_sound("minecraft:oak_trapdoor", true) == "minecraft:block.wooden_trapdoor.open");
    assert(sound::door_toggle_sound("minecraft:exposed_copper_trapdoor", false) == "minecraft:block.copper_trapdoor.close");
    assert(sound::door_toggle_sound("minecraft:oak_fence_gate", true) == "minecraft:block.fence_gate.open");
    assert(sound::door_toggle_sound("minecraft:warped_fence_gate", false) == "minecraft:block.nether_wood_fence_gate.close");
    assert(sound::bedrock_door_toggle_sound("minecraft:oak_door", true) == "random.door_open");
    assert(sound::bedrock_door_toggle_sound("minecraft:copper_door", false) == "close.copper_door");
    assert(sound::bedrock_door_toggle_sound("minecraft:oak_trapdoor", true) == "open.wooden_trapdoor");
    assert(sound::bedrock_door_toggle_sound("minecraft:oak_fence_gate", false) == "close.fence_gate");
}

fn test_bell_redstone_and_block_event_packets() {
    var w = world::World {};
    init_door_world(w, 1007);
    place_floor(w, 8, 16, 4, 8, 14);

    let bell_off = state_id("minecraft:bell[attachment=floor,facing=north,powered=false]");
    let bell_on = state_id("minecraft:bell[attachment=floor,facing=north,powered=true]");
    let lever_off = state_id("minecraft:lever[face=floor,facing=north,powered=false]");

    assert(redstone::is_bell(bell_off));
    assert(redstone::is_bell(bell_on));

    world::set_block(w, 11, 5, 10, bell_off);
    world::set_block(w, 10, 5, 10, lever_off);

    // Powering adjacent lever transitions bell powered=false -> powered=true.
    assert(redstone::interact_block(w, 10, 5, 10));
    assert(world::get_block(w, 11, 5, 10) == bell_on);

    // Depowering lever transitions bell powered=true -> powered=false.
    assert(redstone::interact_block(w, 10, 5, 10));
    assert(world::get_block(w, 11, 5, 10) == bell_off);

    // Java & Bedrock BlockEvent + Bell BlockActorData packet encoders produce valid framed bytes.
    var jbe: u8[>..] = [];
    java_packets::encode_block_event(jbe, 11, 5, 10, 1, 2, java_packets::JAVA_BLOCK_ID_BELL);
    assert(jbe.len > 10);

    var bbe: u8[>..] = [];
    bedrock_packets::encode_block_event(bbe, 11, 5, 10, bedrock_packets::BLOCK_EVENT_BELL_RING, 2);
    assert(bbe.len > 6);

    var bba: u8[>..] = [];
    bedrock_packets::encode_bell_block_actor_data(bba, 11, 5, 10, 2);
    assert(bba.len > 20);
}

fn run_all() {
    test_wooden_door_hand_toggle_and_half_sync();
    test_iron_door_redstone_only_and_half_power_sync();
    test_trapdoor_and_fence_gate_parity();
    test_door_support_break_cascade();
    test_stone_button_door_pulse();
    test_door_placement_state_parity();
    test_hand_toggle_survives_redstone_propagate();
    test_door_trapdoor_gate_sounds();
    test_bell_redstone_and_block_event_packets();
    print("[PASS] test_door_parity\n");
}
