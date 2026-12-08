// Comprehensive edition-agnostic right-click functional block interaction engine (Java 26.3 & Bedrock 1.26.66).
// Covers: Note Block (pitch + instrument), Cake & Candle Cakes, Composter, Cauldron (water/lava/powder snow),
// Campfire & Soul Campfire, Candles, Respawn Anchor, Bell, Jukebox, Dragon Egg, Sweet Berry Bush, Cave Vines,
// Beehive & Bee Nest, End Portal Frame, Flower Pot & Potted Plants, Lectern, Chiseled Bookshelf, Redstone Ore,
// Hoe tilling, Shovel pathing, Axe log stripping & copper de-waxing, Honeycomb copper waxing, and Workstation menus.
//
// Public invariants:
// - Edition-agnostic door/trapdoor/fence-gate predicates (`is_door_block` excludes trapdoors) and deterministic
//   `compute_door_hinge` returning strictly `"left"` or `"right"`.
namespace interact;

import std;
import math;
import gameplay.blocks;
import world.world;
import world.weather;
import world.redstone;

import world.interact.functional_types;

// Module-level reusable scratch buffers (Standards §16.7 / VP-PF03: zero per-block data-stack churn).
// Disjoint ownership prevents aliasing across predicate and interaction call chains:
// - g_fd_pred_name:  leaf is_*_block predicates only
// - g_fd_name:       primary block name in interact_{door,trapdoor,fence_gate}_dim
// - g_fd_other_name: partner half block name in interact_door_dim
// - g_fd_state:      canonical block-state string in hinge/door/gate/bed helpers
// - g_fd_prop:       property value scratch for redstone::get_prop_value
var g_fd_pred_name:  u8[>..] = [];
var g_fd_name:       u8[>..] = [];
var g_fd_other_name: u8[>..] = [];
var g_fd_state:      u8[>..] = [];
var g_fd_prop:       u8[>..] = [];

fn is_door_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    g_fd_pred_name.clear();
    blocks::append_name(id, g_fd_pred_name);
    return str_has_suffix(g_fd_pred_name, "_door") && !str_has_suffix(g_fd_pred_name, "_trapdoor");
}

fn is_iron_door(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    g_fd_pred_name.clear();
    blocks::append_name(id, g_fd_pred_name);
    return g_fd_pred_name == "minecraft:iron_door";
}

fn is_trapdoor_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    g_fd_pred_name.clear();
    blocks::append_name(id, g_fd_pred_name);
    return str_has_suffix(g_fd_pred_name, "_trapdoor");
}

fn is_iron_trapdoor(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    g_fd_pred_name.clear();
    blocks::append_name(id, g_fd_pred_name);
    return g_fd_pred_name == "minecraft:iron_trapdoor";
}

fn is_fence_gate_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    g_fd_pred_name.clear();
    blocks::append_name(id, g_fd_pred_name);
    return str_has_suffix(g_fd_pred_name, "_fence_gate");
}

// Vanilla DoorBlock.getHinge() placement hinge resolver ("left" or "right").
fn compute_door_hinge_dim(
    w:       world::World&,
    dim:     i32,
    x:       i32,
    y:       i32,
    z:       i32,
    facing:  const u8[:],
    click_x: f32,
    click_z: f32,
) -> const u8[:] {
    var step_x: i32 = 0;
    var step_z: i32 = 0;
    var lx:     i32 = 0;
    var lz:     i32 = 0;
    var rx:     i32 = 0;
    var rz:     i32 = 0;
    if facing == "north" {
        step_z = -1;
        lx = -1;
        rx = 1;
    } else if facing == "south" {
        step_z = 1;
        lx = 1;
        rx = -1;
    } else if facing == "east" {
        step_x = 1;
        lz = -1;
        rz = 1;
    } else {
        step_x = -1;
        lz = 1;
        rz = -1;
    }

    let lb_lo = world::get_block_dim(w, dim, x + lx, y, z + lz);
    let lb_hi = world::get_block_dim(w, dim, x + lx, y + 1, z + lz);
    let rb_lo = world::get_block_dim(w, dim, x + rx, y, z + rz);
    let rb_hi = world::get_block_dim(w, dim, x + rx, y + 1, z + rz);

    var score: i32 = 0;
    if blocks::is_solid(lb_lo) && !is_door_block(lb_lo) { score--; }
    if blocks::is_solid(lb_hi) && !is_door_block(lb_hi) { score--; }
    if blocks::is_solid(rb_lo) && !is_door_block(rb_lo) { score++; }
    if blocks::is_solid(rb_hi) && !is_door_block(rb_hi) { score++; }

    var has_left_door = false;
    if is_door_block(lb_lo) {
        g_fd_state.clear();
        blocks::append_canonical_state(lb_lo, g_fd_state);
        if redstone::has_sub(g_fd_state, "half=lower") { has_left_door = true; }
    }
    var has_right_door = false;
    if is_door_block(rb_lo) {
        g_fd_state.clear();
        blocks::append_canonical_state(rb_lo, g_fd_state);
        if redstone::has_sub(g_fd_state, "half=lower") { has_right_door = true; }
    }

    if (!has_left_door || has_right_door) && score <= 0 {
        if (!has_right_door || has_left_door) && score >= 0 {
            let right_side = (step_x < 0 && click_z < 0.5)
                || (step_x > 0 && click_z > 0.5)
                || (step_z < 0 && click_x > 0.5)
                || (step_z > 0 && click_x < 0.5);
            return if right_side { "right" } else { "left" };
        }
        return "left";
    }
    return "right";
}

fn compute_door_hinge(
    w:       world::World&,
    x:       i32,
    y:       i32,
    z:       i32,
    facing:  const u8[:],
    click_x: f32,
    click_z: f32,
) -> const u8[:] {
    return compute_door_hinge_dim(w, world::DIM_OVERWORLD, x, y, z, facing, click_x, click_z);
}

fn door_toggle_sounds(bname: const u8[:], is_open: bool) -> const u8[:], const u8[:] {
    if redstone::has_sub(bname, "iron") {
        return if is_open { "minecraft:block.iron_door.open" } else { "minecraft:block.iron_door.close" },
               if is_open { "open.iron_door" } else { "close.iron_door" };
    }
    if redstone::has_sub(bname, "copper") {
        return if is_open { "minecraft:block.copper_door.open" } else { "minecraft:block.copper_door.close" },
               if is_open { "open.copper_door" } else { "close.copper_door" };
    }
    if redstone::has_sub(bname, "bamboo") {
        return if is_open { "minecraft:block.bamboo_wood_door.open" } else { "minecraft:block.bamboo_wood_door.close" },
               if is_open { "open.bamboo_wood_door" } else { "close.bamboo_wood_door" };
    }
    if redstone::has_sub(bname, "cherry") {
        return if is_open { "minecraft:block.cherry_wood_door.open" } else { "minecraft:block.cherry_wood_door.close" },
               if is_open { "open.cherry_wood_door" } else { "close.cherry_wood_door" };
    }
    if redstone::has_sub(bname, "crimson") || redstone::has_sub(bname, "warped") {
        return if is_open { "minecraft:block.nether_wood_door.open" } else { "minecraft:block.nether_wood_door.close" },
               if is_open { "open.nether_wood_door" } else { "close.nether_wood_door" };
    }
    return if is_open { "minecraft:block.wooden_door.open" } else { "minecraft:block.wooden_door.close" },
           if is_open { "random.door_open" } else { "random.door_close" };
}

fn trapdoor_toggle_sounds(bname: const u8[:], is_open: bool) -> const u8[:], const u8[:] {
    if redstone::has_sub(bname, "iron") {
        return if is_open { "minecraft:block.iron_trapdoor.open" } else { "minecraft:block.iron_trapdoor.close" },
               if is_open { "open.iron_trapdoor" } else { "close.iron_trapdoor" };
    }
    if redstone::has_sub(bname, "copper") {
        return if is_open { "minecraft:block.copper_trapdoor.open" } else { "minecraft:block.copper_trapdoor.close" },
               if is_open { "open.copper_trapdoor" } else { "close.copper_trapdoor" };
    }
    if redstone::has_sub(bname, "bamboo") {
        return if is_open { "minecraft:block.bamboo_wood_trapdoor.open" } else { "minecraft:block.bamboo_wood_trapdoor.close" },
               if is_open { "open.bamboo_wood_trapdoor" } else { "close.bamboo_wood_trapdoor" };
    }
    if redstone::has_sub(bname, "cherry") {
        return if is_open { "minecraft:block.cherry_wood_trapdoor.open" } else { "minecraft:block.cherry_wood_trapdoor.close" },
               if is_open { "open.cherry_wood_trapdoor" } else { "close.cherry_wood_trapdoor" };
    }
    if redstone::has_sub(bname, "crimson") || redstone::has_sub(bname, "warped") {
        return if is_open { "minecraft:block.nether_wood_trapdoor.open" } else { "minecraft:block.nether_wood_trapdoor.close" },
               if is_open { "open.nether_wood_trapdoor" } else { "close.nether_wood_trapdoor" };
    }
    return if is_open { "minecraft:block.wooden_trapdoor.open" } else { "minecraft:block.wooden_trapdoor.close" },
           if is_open { "open.wooden_trapdoor" } else { "close.wooden_trapdoor" };
}

fn fence_gate_toggle_sounds(bname: const u8[:], is_open: bool) -> const u8[:], const u8[:] {
    if redstone::has_sub(bname, "bamboo") {
        return if is_open { "minecraft:block.bamboo_wood_fence_gate.open" } else { "minecraft:block.bamboo_wood_fence_gate.close" },
               if is_open { "open.bamboo_wood_fence_gate" } else { "close.bamboo_wood_fence_gate" };
    }
    if redstone::has_sub(bname, "cherry") {
        return if is_open { "minecraft:block.cherry_wood_fence_gate.open" } else { "minecraft:block.cherry_wood_fence_gate.close" },
               if is_open { "open.cherry_wood_fence_gate" } else { "close.cherry_wood_fence_gate" };
    }
    if redstone::has_sub(bname, "crimson") || redstone::has_sub(bname, "warped") {
        return if is_open { "minecraft:block.nether_wood_fence_gate.open" } else { "minecraft:block.nether_wood_fence_gate.close" },
               if is_open { "open.nether_wood_fence_gate" } else { "close.nether_wood_fence_gate" };
    }
    return if is_open { "minecraft:block.fence_gate.open" } else { "minecraft:block.fence_gate.close" },
           if is_open { "open.fence_gate" } else { "close.fence_gate" };
}

// Hand-toggle a door (rejects iron_door; syncs lower & upper halves preserving facing/hinge/powered).
fn interact_door_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_door_block(cur) || is_iron_door(cur) { return res; }
    let next, ok = redstone::toggle_bool_prop(cur, "open");
    if !ok { return res; }
    world::set_block_dim(w, dim, x, y, z, next);
    let now_open = redstone::get_prop_bool(next, "open");
    res.handled = true;
    res.block_changed = true;
    res.new_state = next;
    res.trigger_redstone = true;

    g_fd_name.clear();
    blocks::append_name(cur, g_fd_name);
    g_fd_state.clear();
    blocks::append_canonical_state(cur, g_fd_state);
    let is_lower = redstone::has_sub(g_fd_state, "half=lower");
    let is_upper = !is_lower && redstone::has_sub(g_fd_state, "half=upper");
    let other_y = if is_lower { y + 1 } else { y - 1 };
    let want_half: const u8[:] = if is_lower { "half=upper" } else { "half=lower" };
    if (is_lower || is_upper) && other_y >= -64 && other_y <= 319 {
        let other = world::get_block_dim(w, dim, x, other_y, z);
        if is_door_block(other) && !is_iron_door(other) {
            g_fd_other_name.clear();
            blocks::append_name(other, g_fd_other_name);
            g_fd_state.clear();
            blocks::append_canonical_state(other, g_fd_state);
            if g_fd_other_name == g_fd_name && redstone::has_sub(g_fd_state, want_half) {
                let onext, ook = redstone::set_bool_prop(other, "open", now_open);
                if ook {
                    world::set_block_dim(w, dim, x, other_y, z, onext);
                    res.has_second_block = true;
                    res.second_x = x;
                    res.second_y = other_y;
                    res.second_z = z;
                    res.second_state = onext;
                }
            }
        }
    }
    let jsnd, bsnd = door_toggle_sounds(g_fd_name, now_open);
    set_result_sound(res, jsnd, bsnd, 1.0, 1.0);
    return res;
}

fn interact_door(w: world::World&, x: i32, y: i32, z: i32) -> InteractResult {
    return interact_door_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Hand-toggle a trapdoor (rejects iron_trapdoor).
fn interact_trapdoor_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_trapdoor_block(cur) || is_iron_trapdoor(cur) { return res; }
    let next, ok = redstone::toggle_bool_prop(cur, "open");
    if !ok { return res; }
    world::set_block_dim(w, dim, x, y, z, next);
    let now_open = redstone::get_prop_bool(next, "open");
    res.handled = true;
    res.block_changed = true;
    res.new_state = next;
    res.trigger_redstone = true;
    g_fd_name.clear();
    blocks::append_name(cur, g_fd_name);
    let jsnd, bsnd = trapdoor_toggle_sounds(g_fd_name, now_open);
    set_result_sound(res, jsnd, bsnd, 1.0, 1.0);
    return res;
}

fn interact_trapdoor(w: world::World&, x: i32, y: i32, z: i32) -> InteractResult {
    return interact_trapdoor_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn opposite_cardinal(dir: const u8[:]) -> const u8[:] {
    if dir == "north" { return "south"; }
    if dir == "south" { return "north"; }
    if dir == "east" { return "west"; }
    if dir == "west" { return "east"; }
    return "";
}

// Hand-toggle a fence gate (vanilla: opening flips facing to open away from player if opposite).
fn interact_fence_gate_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, player_facing: const u8[:]) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_fence_gate_block(cur) { return res; }
    let was_open = redstone::get_prop_bool(cur, "open");
    var updated = cur;
    if !was_open && player_facing.len > 0 {
        g_fd_state.clear();
        blocks::append_canonical_state(cur, g_fd_state);
        g_fd_prop.clear();
        if redstone::get_prop_value(g_fd_state, "facing", g_fd_prop) {
            if g_fd_prop == opposite_cardinal(player_facing) {
                let fnext, fok = redstone::set_prop_str(updated, "facing", player_facing);
                if fok { updated = fnext; }
            }
        }
    }
    let next, ok = redstone::set_bool_prop(updated, "open", !was_open);
    if !ok { return res; }
    world::set_block_dim(w, dim, x, y, z, next);
    res.handled = true;
    res.block_changed = true;
    res.new_state = next;
    res.trigger_redstone = true;
    g_fd_name.clear();
    blocks::append_name(cur, g_fd_name);
    let jsnd, bsnd = fence_gate_toggle_sounds(g_fd_name, !was_open);
    set_result_sound(res, jsnd, bsnd, 1.0, 1.0);
    return res;
}

fn interact_fence_gate(w: world::World&, x: i32, y: i32, z: i32, player_facing: const u8[:]) -> InteractResult {
    return interact_fence_gate_dim(w, world::DIM_OVERWORLD, x, y, z, player_facing);
}

fn is_bed_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    g_fd_pred_name.clear();
    blocks::append_name(id, g_fd_pred_name);
    return str_has_suffix(g_fd_pred_name, "_bed");
}

// Exact vanilla Java 26.3 Overworld sleep eligibility window:
//   - Thunder: anytime
//   - Rain:    12010..23991
//   - Clear:   12542..23459
fn can_sleep_in_overworld(daytime: i64, phase: weather::Phase) -> bool {
    if phase == weather::Phase.Thunder { return true; }
    let tod = ((daytime % world::DAY_LENGTH_TICKS) + world::DAY_LENGTH_TICKS) % world::DAY_LENGTH_TICKS;
    if phase == weather::Phase.Rain {
        return tod >= 12010 && tod <= 23991;
    }
    return tod >= 12542 && tod <= 23459;
}

fn find_bed_other_half(cur: u16, x: i32, y: i32, z: i32) -> i32, i32, i32, bool {
    g_fd_state.clear();
    blocks::append_canonical_state(cur, g_fd_state);
    var dx: i32 = 0;
    var dz: i32 = 0;
    if redstone::has_sub(g_fd_state, "facing=north") { dz = -1; }
    else if redstone::has_sub(g_fd_state, "facing=south") { dz = 1; }
    else if redstone::has_sub(g_fd_state, "facing=west") { dx = -1; }
    else if redstone::has_sub(g_fd_state, "facing=east") { dx = 1; }
    else { return x, y, z, false; }

    if redstone::has_sub(g_fd_state, "part=foot") {
        return x + dx, y, z + dz, true;
    }
    if redstone::has_sub(g_fd_state, "part=head") {
        return x - dx, y, z - dz, true;
    }
    return x, y, z, false;
}

fn is_bed_partner_half(cur: u16, other: u16) -> bool {
    if !is_bed_block(other) { return false; }
    g_fd_state.clear();
    blocks::append_canonical_state(cur, g_fd_state);
    let cur_is_foot = redstone::has_sub(g_fd_state, "part=foot");
    let cur_is_head = !cur_is_foot && redstone::has_sub(g_fd_state, "part=head");
    if !cur_is_foot && !cur_is_head { return false; }
    g_fd_prop.clear();
    if !redstone::get_prop_value(g_fd_state, "facing", g_fd_prop) { return false; }
    let want_part: const u8[:] = if cur_is_foot { "part=head" } else { "part=foot" };

    g_fd_state.clear();
    blocks::append_canonical_state(other, g_fd_state);
    if !redstone::has_sub(g_fd_state, want_part) { return false; }
    g_fd_other_name.clear();
    if !redstone::get_prop_value(g_fd_state, "facing", g_fd_other_name) { return false; }
    return g_fd_other_name == g_fd_prop;
}

// Vanilla Java 26.3 Bed interaction:
//   - Nether / End: destroys both halves and triggers power-5.0 fiery explosion
//   - Overworld: sets respawn point; starts sleep only at night or during thunderstorm; rejects if occupied
fn interact_bed(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> InteractResult {
    var res = InteractResult {};
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_bed_block(cur) { return res; }

    // Nether & End: intentional game design explosion (power 5.0)
    if dim != world::DIM_OVERWORLD {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        res.handled = true;
        res.block_changed = true;
        res.new_state = blocks::AIR;
        res.trigger_explosion = true;
        res.explosion_power = 5.0;
        let ox, oy, oz, has_other = find_bed_other_half(cur, x, y, z);
        if has_other && is_bed_partner_half(cur, world::get_block_dim(w, dim, ox, oy, oz)) {
            world::set_block_dim(w, dim, ox, oy, oz, blocks::AIR);
            res.has_second_block = true;
            res.second_x = ox;
            res.second_y = oy;
            res.second_z = oz;
            res.second_state = blocks::AIR;
        }
        set_result_sound(res, "minecraft:entity.generic.explode", "random.explode", 4.0, 1.0);
        return res;
    }

    var is_occ = redstone::get_prop_bool(cur, "occupied");
    if !is_occ {
        let ox, oy, oz, has_other = find_bed_other_half(cur, x, y, z);
        if has_other {
            let other = world::get_block_dim(w, dim, ox, oy, oz);
            if is_bed_partner_half(cur, other) && redstone::get_prop_bool(other, "occupied") {
                is_occ = true;
            }
        }
    }
    if is_occ {
        res.handled = true;
        res.is_bed_occupied = true;
        res.chat_message = copy_str64("This bed is occupied");
        return res;
    }

    res.handled = true;
    res.set_respawn = true;
    if can_sleep_in_overworld(w.daytime, w.weather_state.phase) {
        res.start_sleep = true;
        res.chat_message = copy_str64("Respawn point set");
    } else {
        res.start_sleep = false;
        res.chat_message = copy_str64("You can sleep only at night or during thunderstorms");
    }
    return res;
}

// --- Jukebox disc tracking ------------------------------------------------------------------
