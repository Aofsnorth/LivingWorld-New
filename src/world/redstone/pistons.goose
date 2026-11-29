// Pistons & Sticky Pistons (12-block push limit & immovable blocks).
namespace redstone;

import std;
import gameplay.blocks;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;

// Vanilla Java 26.3 immovable blocks for pistons & sticky pistons.
fn is_immovable_by_piston(id: u16) -> bool {
    if id == blocks::BEDROCK || id == blocks::OBSIDIAN || id == blocks::CHEST ||
       id == blocks::FURNACE || id == blocks::FURNACE_LIT {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:crying_obsidian" || name == "minecraft:respawn_anchor" ||
       name == "minecraft:reinforced_deepslate" || name == "minecraft:barrier" ||
       name == "minecraft:end_portal_frame" || name == "minecraft:end_portal" ||
       name == "minecraft:nether_portal" || name == "minecraft:end_gateway" ||
       name == "minecraft:command_block" || name == "minecraft:chain_command_block" ||
       name == "minecraft:repeating_command_block" || name == "minecraft:structure_block" ||
       name == "minecraft:jigsaw" || name == "minecraft:spawner" ||
       name == "minecraft:trial_spawner" || name == "minecraft:vault" ||
       name == "minecraft:beacon" || name == "minecraft:enchanting_table" ||
       name == "minecraft:ender_chest" || name == "minecraft:lodestone" ||
       name == "minecraft:piston_head" || name == "minecraft:moving_piston" ||
       name == "minecraft:trapped_chest" || name == "minecraft:barrel" ||
       name == "minecraft:blast_furnace" || name == "minecraft:smoker" ||
       name == "minecraft:hopper" || name == "minecraft:dispenser" ||
       name == "minecraft:dropper" || name == "minecraft:brewing_stand" ||
       name == "minecraft:jukebox" || name == "minecraft:lectern" {
        return true;
    }
    // Extended pistons cannot be pushed or pulled
    if (name == "minecraft:piston" || name == "minecraft:sticky_piston") && get_prop_bool(id, "extended") {
        return true;
    }
    return false;
}

fn build_piston_head_state(f: u8, sticky: bool) -> u16, bool {
    var st: u8[>..] = [];
    format(
        st,
        "minecraft:piston_head[facing=",
        dir_name(f),
        ",short=false,type=",
        if sticky { "sticky" } else { "normal" },
        "]",
    );
    let nid = blocks::id_by_state_str(st);
    if nid >= 0 { return nid as u16, true; }
    return blocks::AIR, false;
}

// Attempts to extend piston/sticky_piston at (px, py, pz). Enforces 12-block push limit
// and immovable blocks (bedrock, obsidian, crying obsidian, extended pistons, etc.).
fn try_extend_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    let cur = world::get_block(w, px, py, pz);
    if !is_any_piston(cur) || get_prop_bool(cur, "extended") { return false; }

    let f = get_facing(cur);
    if f == DIR_NONE { return false; }
    let dx = dir_dx(f);
    let dy = dir_dy(f);
    let dz = dir_dz(f);
    let sticky = is_sticky_piston(cur);

    // Scan push chain up to PISTON_PUSH_LIMIT (12) blocks
    var chain: u16[12] = [blocks::AIR; 12];
    var count: i32     = 0;
    while true {
        let tx = px + dx * (count + 1);
        let ty = py + dy * (count + 1);
        let tz = pz + dz * (count + 1);
        let blk = world::get_block(w, tx, ty, tz);
        if is_replaceable(blk) { break; }
        if is_immovable_by_piston(blk) { return false; }
        if count >= PISTON_PUSH_LIMIT { return false; }
        chain[count] = blk;
        count++;
    }

    // Shift blocks from farthest to nearest
    var i = count - 1;
    while i >= 0 {
        let dest_x = px + dx * (i + 2);
        let dest_y = py + dy * (i + 2);
        let dest_z = pz + dz * (i + 2);
        world::set_block(w, dest_x, dest_y, dest_z, chain[i]);
        changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: chain[i] });
        i--;
    }

    // Place piston head at (px + dx, py + dy, pz + dz)
    let head_id, hok = build_piston_head_state(f, sticky);
    if hok {
        world::set_block(w, px + dx, py + dy, pz + dz, head_id);
        changed.push(ChangedBlock { x: px + dx, y: py + dy, z: pz + dz, state: head_id });
    }

    // Mark piston base extended=true
    let ext_id, eok = set_bool_prop(cur, "extended", true);
    if eok {
        world::set_block(w, px, py, pz, ext_id);
        changed.push(ChangedBlock { x: px, y: py, z: pz, state: ext_id });
    }
    let _ = notify_observers(w, px + dx, py + dy, pz + dz);
    return true;
}

// Retracts an extended piston/sticky_piston at (px, py, pz). Sticky piston pulls 1 movable block.
fn try_retract_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    let cur = world::get_block(w, px, py, pz);
    if !is_any_piston(cur) || !get_prop_bool(cur, "extended") { return false; }

    let f = get_facing(cur);
    if f == DIR_NONE { return false; }
    let dx = dir_dx(f);
    let dy = dir_dy(f);
    let dz = dir_dz(f);
    let sticky = is_sticky_piston(cur);

    let hx = px + dx;
    let hy = py + dy;
    let hz = pz + dz;
    if is_piston_head(world::get_block(w, hx, hy, hz)) {
        world::set_block(w, hx, hy, hz, blocks::AIR);
        changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: blocks::AIR });
    }

    if sticky {
        let pull_x = px + dx * 2;
        let pull_y = py + dy * 2;
        let pull_z = pz + dz * 2;
        let pull_blk = world::get_block(w, pull_x, pull_y, pull_z);
        if !is_replaceable(pull_blk) && !is_immovable_by_piston(pull_blk) {
            world::set_block(w, hx, hy, hz, pull_blk);
            changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: pull_blk });
            world::set_block(w, pull_x, pull_y, pull_z, blocks::AIR);
            changed.push(ChangedBlock { x: pull_x, y: pull_y, z: pull_z, state: blocks::AIR });
            let _ = notify_observers(w, pull_x, pull_y, pull_z);
        }
    }

    let ret_id, rok = set_bool_prop(cur, "extended", false);
    if rok {
        world::set_block(w, px, py, pz, ret_id);
        changed.push(ChangedBlock { x: px, y: py, z: pz, state: ret_id });
    }
    let _ = notify_observers(w, hx, hy, hz);
    return true;
}

fn update_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) {
    let cur = world::get_block(w, px, py, pz);
    if !is_any_piston(cur) { return; }
    let f = get_facing(cur);
    let powered = get_power_into_component(w, px, py, pz, f) > 0;
    let extended = get_prop_bool(cur, "extended");
    if powered && !extended {
        let _ = try_extend_piston(w, px, py, pz, changed);
    } else if !powered && extended {
        let _ = try_retract_piston(w, px, py, pz, changed);
    }
}
