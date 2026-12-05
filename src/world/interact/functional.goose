// Comprehensive edition-agnostic right-click functional block interaction engine (Java 26.3 & Bedrock 1.26.66).
// Covers: Note Block (pitch + instrument), Cake & Candle Cakes, Composter, Cauldron (water/lava/powder snow),
// Campfire & Soul Campfire, Candles, Respawn Anchor, Bell, Jukebox, Dragon Egg, Sweet Berry Bush, Cave Vines,
// Beehive & Bee Nest, End Portal Frame, Flower Pot & Potted Plants, Lectern, Chiseled Bookshelf, Redstone Ore,
// Hoe tilling, Shovel pathing, Axe log stripping & copper de-waxing, Honeycomb copper waxing, and Workstation menus.
//
// Public invariants:
// - Sneaking (`sneaking == true`) or air-like target blocks short-circuit immediately with `handled = false`.
// - `interact_functional_block_dim` handles dimension-sensitive Respawn Anchor (non-Nether power-5.0 explosion)
//   and End Portal Frame (3x3 ring completion ignition) before dispatching `part1 -> part2 -> part3`.
// - `interact_functional_block` delegates to `interact_functional_block_dim` with `world::DIM_OVERWORLD`.
namespace interact;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import world.world;
import world.redstone;

import world.interact.functional_types;
import world.interact.functional_doors;
import world.interact.functional_blocks;
import world.interact.functional_world;
import world.interact.functional_tools;

// Reusable non-aliasing scratch buffers and lazily cached block ID for functional dispatch.
var _func_bname_buf:      u8[>..] = [];
var _func_iname_buf:      u8[>..] = [];
var _func_frame_name_buf: u8[>..] = [];
var _func_end_portal_id:  u16     = blocks::AIR;
var _func_end_portal_ok:  bool    = false;

// Relative (dcx, dcz) offsets from a filled End Portal Frame to the center of the 3x3 interior across all 12 frame slots:
// north row (3, facing south), south row (3, facing north), west row (3, facing east), east row (3, facing west).
const END_RING_DCX: i32[12] = [-1, 0, 1, -1, 0, 1, 2, 2, 2, -2, -2, -2];
const END_RING_DCZ: i32[12] = [2, 2, 2, -2, -2, -2, -1, 0, 1, -1, 0, 1];

fn ensure_end_portal_block_id() -> u16 {
    if !_func_end_portal_ok {
        _func_end_portal_id = blocks::id_by_name("minecraft:end_portal");
        _func_end_portal_ok = true;
    }
    return _func_end_portal_id;
}

fn is_filled_end_portal_frame(id: u16, expected_dir: u8) -> bool {
    if blocks::is_air_like(id) { return false; }
    _func_frame_name_buf.clear();
    blocks::append_name(id, _func_frame_name_buf);
    if _func_frame_name_buf != "minecraft:end_portal_frame" { return false; }
    return redstone::get_prop_bool(id, "eye") && redstone::get_facing(id) == expected_dir;
}

fn check_end_portal_ring_dim(w: world::World&, dim: i32, cx: i32, y: i32, cz: i32) -> bool {
    var off: i32 = -1;
    while off <= 1 {
        let nb, nok = world::get_block_if_loaded_dim(w, dim, cx + off, y, cz - 2);
        if !nok || !is_filled_end_portal_frame(nb, redstone::DIR_SOUTH) { return false; }
        let sb, sok = world::get_block_if_loaded_dim(w, dim, cx + off, y, cz + 2);
        if !sok || !is_filled_end_portal_frame(sb, redstone::DIR_NORTH) { return false; }
        let wb, wok = world::get_block_if_loaded_dim(w, dim, cx - 2, y, cz + off);
        if !wok || !is_filled_end_portal_frame(wb, redstone::DIR_EAST) { return false; }
        let eb, eok = world::get_block_if_loaded_dim(w, dim, cx + 2, y, cz + off);
        if !eok || !is_filled_end_portal_frame(eb, redstone::DIR_WEST) { return false; }
        off++;
    }
    return true;
}

fn try_ignite_end_portal_ring_dim(w: world::World&, dim: i32, fx: i32, fy: i32, fz: i32) -> bool {
    let ep_id = ensure_end_portal_block_id();
    if ep_id == blocks::AIR { return false; }
    for k in 12 {
        let cx = fx + END_RING_DCX[k];
        let cz = fz + END_RING_DCZ[k];
        if check_end_portal_ring_dim(w, dim, cx, fy, cz) {
            var dz: i32 = -1;
            while dz <= 1 {
                var dx: i32 = -1;
                while dx <= 1 {
                    world::set_block_dim(w, dim, cx + dx, fy, cz + dz, ep_id);
                    dx++;
                }
                dz++;
            }
            return true;
        }
    }
    return false;
}

fn interact_respawn_anchor_dim(
    w:     world::World&,
    dim:   i32,
    x:     i32,
    y:     i32,
    z:     i32,
    cur:   u16,
    iname: const u8[:],
) -> InteractResult {
    var res = InteractResult {};
    let ch = redstone::get_prop_int(cur, "charges", 0);
    if iname == "minecraft:glowstone" {
        if ch < 4 {
            let next, ok = redstone::set_prop_int(cur, "charges", ch + 1);
            if ok {
                world::set_block_dim(w, dim, x, y, z, next);
                res.handled = true;
                res.block_changed = true;
                res.new_state = next;
                res.consume_held = true;
                res.trigger_redstone = true;
                set_result_sound(res, "minecraft:block.respawn_anchor.charge", "respawn_anchor.charge", 1.0, 1.0);
                return res;
            }
        }
        return res;
    }
    if ch > 0 {
        if dim != world::DIM_NETHER {
            // Non-Nether activation: clear anchor and flag vanilla power-5.0 explosion (mirrors interact_bed).
            world::set_block_dim(w, dim, x, y, z, blocks::AIR);
            res.handled = true;
            res.block_changed = true;
            res.new_state = blocks::AIR;
            res.trigger_explosion = true;
            res.explosion_power = 5.0;
            res.trigger_redstone = true;
            set_result_sound(res, "minecraft:entity.generic.explode", "random.explode", 4.0, 1.0);
            return res;
        }
        res.handled = true;
        res.set_respawn = true;
        res.chat_message = copy_str64("Respawn point set");
        set_result_sound(res, "minecraft:block.respawn_anchor.set_spawn", "respawn_anchor.set_spawn", 1.0, 1.0);
        return res;
    }
    return res;
}

fn interact_end_portal_frame_dim(
    w:     world::World&,
    dim:   i32,
    x:     i32,
    y:     i32,
    z:     i32,
    cur:   u16,
    iname: const u8[:],
) -> InteractResult {
    var res = InteractResult {};
    if !redstone::get_prop_bool(cur, "eye") && iname == "minecraft:ender_eye" {
        let next, ok = redstone::set_bool_prop(cur, "eye", true);
        if ok {
            world::set_block_dim(w, dim, x, y, z, next);
            let ignited = try_ignite_end_portal_ring_dim(w, dim, x, y, z);
            res.handled = true;
            res.block_changed = true;
            res.new_state = next;
            res.consume_held = true;
            res.trigger_redstone = true;
            if ignited {
                set_result_sound(res, "minecraft:block.end_portal.spawn", "block.end_portal.spawn", 1.0, 1.0);
            } else {
                set_result_sound(res, "minecraft:block.end_portal_frame.fill", "block.end_portal_frame.fill", 1.0, 1.0);
            }
            return res;
        }
    }
    return res;
}

// --- Main Functional Block Right-Click Dispatcher -------------------------------------------

fn interact_functional_block_dim(
    w:           world::World&,
    dim:         i32,
    x:           i32,
    y:           i32,
    z:           i32,
    held_item:   u16,
    player_food: i32,
    creative:    bool,
    sneaking:    bool,
) -> InteractResult {
    var res = InteractResult {};
    if sneaking { return res; }

    let cur = world::get_block_dim(w, dim, x, y, z);
    if blocks::is_air_like(cur) { return res; }

    _func_bname_buf.clear();
    blocks::append_name(cur, _func_bname_buf);
    _func_iname_buf.clear();
    if held_item != item::ITEM_AIR {
        item::append_name(held_item, _func_iname_buf);
    }

    if _func_bname_buf == "minecraft:respawn_anchor" {
        return interact_respawn_anchor_dim(w, dim, x, y, z, cur, _func_iname_buf);
    }
    if _func_bname_buf == "minecraft:end_portal_frame" {
        return interact_end_portal_frame_dim(w, dim, x, y, z, cur, _func_iname_buf);
    }

    let is_igniter = _func_iname_buf == "minecraft:flint_and_steel" || _func_iname_buf == "minecraft:fire_charge";
    let is_shovel = str_has_suffix(_func_iname_buf, "_shovel");
    let is_axe = str_has_suffix(_func_iname_buf, "_axe");

    let r1 = interact_functional_blocks_part1(w, dim, x, y, z, cur, _func_bname_buf, held_item, _func_iname_buf, player_food, creative, is_igniter);
    if r1.handled { return r1; }

    let r2 = interact_functional_blocks_part2(w, dim, x, y, z, cur, _func_bname_buf, held_item, _func_iname_buf, is_igniter, is_shovel);
    if r2.handled { return r2; }

    return interact_functional_blocks_part3(w, dim, x, y, z, cur, _func_bname_buf, held_item, _func_iname_buf, creative, is_shovel, is_axe);
}

fn interact_functional_block(
    w:           world::World&,
    x:           i32,
    y:           i32,
    z:           i32,
    held_item:   u16,
    player_food: i32,
    creative:    bool,
    sneaking:    bool,
) -> InteractResult {
    return interact_functional_block_dim(w, world::DIM_OVERWORLD, x, y, z, held_item, player_food, creative, sneaking);
}
