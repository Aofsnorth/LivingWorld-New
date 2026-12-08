// Vanilla Java 26.3 neighbor-update order, observer 2-tick pulse trigger helper,
// and block support/survival rules (`can_survive`).
// Zero hardcoded raw block IDs: all block identification uses `blocks::*`.
//
// Public invariants:
// - `collect_neighbor_updates` and `trigger_adjacent_observers_dim` iterate strictly in Java 26.3 `UPDATE_ORDER`
//   (WEST, EAST, DOWN, UP, NORTH, SOUTH) over loaded chunks only (`get_block_if_loaded_dim`).
namespace world;

import std;
import gameplay.blocks;
import world.chunk;
import world.fire_flammability;
import world.world.types;
import world.world.scheduler;
import world.world.chunks;

// ============================================================================
// Vanilla Java 26.3 Neighbor-Update Direction Order
// (net.minecraft.world.level.redstone.NeighborUpdater.UPDATE_ORDER)
// ============================================================================
import world.world.support_predicates;
import world.world.support_place;

// Hoisted non-aliasing module-level scratch buffers for zero-allocation observer & block-support checks.
var g_sup_obs_name:       u8[>..]          = [];
var g_sup_obs_state:      u8[>..]          = [];
var g_sup_obs_trig_state: u8[>..]          = [];
var g_sup_obs_step_state: u8[>..]          = [];
var g_sup_obs_next_state: u8[>..]          = [];
var g_sup_surv_name:      u8[>..]          = [];
var g_sup_surv_state:     u8[>..]          = [];
var g_sup_surv_nb_name:   u8[>..]          = [];
var g_sup_surv_nb_state:  u8[>..]          = [];
var g_sup_portal_name:    u8[>..]          = [];
var g_sup_dep_name:       u8[>..]          = [];
var g_sup_dep_state:      u8[>..]          = [];
var g_sup_break_queue:    NeighborPos[>..] = [];
var g_wsup_side_name:     u8[>..]          = [];

const WSUP_I32_MIN: i64 = -2147483648;
const WSUP_I32_MAX: i64 = 2147483647;

fn wsup_add_i32(base: i32, delta: i32) -> i32, bool {
    let sum = (base as i64) + delta;
    if sum < WSUP_I32_MIN || sum > WSUP_I32_MAX {
        return 0, false;
    }
    return sum as i32, true;
}

fn wsup_offset_xyz(x: i32, y: i32, z: i32, dx: i32, dy: i32, dz: i32) -> i32, i32, i32, bool {
    let nx, ok_x = wsup_add_i32(x, dx);
    let ny, ok_y = wsup_add_i32(y, dy);
    let nz, ok_z = wsup_add_i32(z, dz);
    if !ok_x || !ok_y || !ok_z {
        return 0, 0, 0, false;
    }
    return nx, ny, nz, true;
}

fn wsup_get_block_offset_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, dx: i32, dy: i32, dz: i32) -> u16 {
    let nx, ny, nz, ok = wsup_offset_xyz(x, y, z, dx, dy, dz);
    if !ok { return blocks::AIR; }
    return get_block_dim(w, dim, nx, ny, nz);
}

fn wsup_dir_from_xz(fdx: i32, fdz: i32) -> u8 {
    if fdx < 0 { return NEIGHBOR_DIR_WEST; }
    if fdx > 0 { return NEIGHBOR_DIR_EAST; }
    if fdz < 0 { return NEIGHBOR_DIR_NORTH; }
    return NEIGHBOR_DIR_SOUTH;
}

fn wsup_is_sturdy_side_support(id: u16, face_dir: u8) -> bool {
    if is_full_side_support(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    g_wsup_side_name.clear();
    blocks::append_name(id, g_wsup_side_name);
    if sup_str_ends_with(g_wsup_side_name, "_stairs") {
        return is_stair_sturdy_side_face(id, face_dir);
    }
    return false;
}

fn collect_neighbor_updates(
    w:        World&,
    dim:      i32,
    x:        i32,
    y:        i32,
    z:        i32,
    skip_dir: i32,
    out:      NeighborPos[>..]&,
) -> i32 {
    let order = neighbor_update_order();
    var count: i32 = 0;
    for i in 6 {
        let off = order[i];
        if skip_dir >= 0 && off.dir == skip_dir { continue; }
        let nx, ny, nz, ok_off = wsup_offset_xyz(x, y, z, off.dx, off.dy, off.dz);
        if !ok_off { continue; }
        let _, ok = get_block_if_loaded_dim(w, dim, nx, ny, nz);
        if ok {
            out.push(NeighborPos { dim: dim, x: nx, y: ny, z: nz, dir: off.dir });
            count++;
        }
    }
    return count;
}

// ============================================================================
// Observer 2-Tick Pulse Trigger Helper (Java 26.3 ObserverBlock)
// ============================================================================

fn is_observer_block(state: u16) -> bool {
    if blocks::is_air_like(state) { return false; }
    g_sup_obs_name.clear();
    blocks::append_name(state, g_sup_obs_name);
    return g_sup_obs_name == "minecraft:observer";
}

fn observer_is_powered(state: u16) -> bool {
    if !is_observer_block(state) { return false; }
    g_sup_obs_state.clear();
    blocks::append_canonical_state(state, g_sup_obs_state);
    return sup_str_has_sub(g_sup_obs_state, "powered=true");
}

// Checks all 6 neighbors around (bx, by, bz) in vanilla WEST, EAST, DOWN, UP, NORTH, SOUTH
// order and schedules a 2-tick TICK_KIND_REDSTONE pulse for any loaded unpowered observer
// whose facing points directly at (bx, by, bz).
fn trigger_adjacent_observers_dim(w: World&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    let order = neighbor_update_order();
    var triggered: i32 = 0;
    for i in 6 {
        let off = order[i];
        let ox, oy, oz, ok_off = wsup_offset_xyz(bx, by, bz, off.dx, off.dy, off.dz);
        if !ok_off { continue; }
        let ob, ok = get_block_if_loaded_dim(w, dim, ox, oy, oz);
        if !ok || !is_observer_block(ob) { continue; }
        g_sup_obs_trig_state.clear();
        blocks::append_canonical_state(ob, g_sup_obs_trig_state);
        let facing, ok_f = neighbor_dir_from_state(g_sup_obs_trig_state);
        if !ok_f { continue; }
        // Observer at (bx + off) watches (bx, by, bz) iff facing == opposite(off.dir).
        if facing == neighbor_dir_opposite(off.dir) && !sup_str_has_sub(g_sup_obs_trig_state, "powered=true") {
            if !has_scheduled_tick(w, dim, ox, oy, oz, TICK_KIND_REDSTONE) {
                schedule_tick_priority(w, dim, ox, oy, oz, 2, TICK_KIND_REDSTONE, TickPriority.Normal);
                triggered++;
            }
        }
    }
    return triggered;
}

fn trigger_adjacent_observers(w: World&, bx: i32, by: i32, bz: i32) -> i32 {
    return trigger_adjacent_observers_dim(w, DIM_OVERWORLD, bx, by, bz);
}

// Advances an observer at (dim, x, y, z) through its Java 26.3 2-tick pulse cycle:
// - powered=false -> sets powered=true and schedules 2-tick turn-off tick.
// - powered=true  -> sets powered=false.
fn step_observer_pulse_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || !is_observer_block(cur) { return false; }
    g_sup_obs_step_state.clear();
    blocks::append_canonical_state(cur, g_sup_obs_step_state);
    let facing, ok_f = neighbor_dir_from_state(g_sup_obs_step_state);
    if !ok_f { return false; }
    let was_powered = sup_str_has_sub(g_sup_obs_step_state, "powered=true");

    g_sup_obs_next_state.clear();
    if was_powered {
        format(g_sup_obs_next_state, "minecraft:observer[facing=", neighbor_dir_name(facing), ",powered=false]");
    } else {
        format(g_sup_obs_next_state, "minecraft:observer[facing=", neighbor_dir_name(facing), ",powered=true]");
    }
    let next_id = blocks::id_by_state_str(g_sup_obs_next_state);
    if next_id < 0 || next_id > 65535 { return false; }
    let _ = set_block_dim_raw(w, dim, x, y, z, next_id as u16);
    if !was_powered {
        schedule_tick_priority(w, dim, x, y, z, 2, TICK_KIND_REDSTONE, TickPriority.Normal);
    }
    return true;
}

// ============================================================================
// Vanilla Java 26.3 Block Support / Survival Rules (`can_survive`)
// ============================================================================

fn sup_is_rail_name(name: const u8[:]) -> bool {
    return name == "minecraft:rail"
        || name == "minecraft:powered_rail"
        || name == "minecraft:detector_rail"
        || name == "minecraft:activator_rail";
}

fn sup_is_torch_name(name: const u8[:]) -> bool {
    return name == "minecraft:torch"
        || name == "minecraft:soul_torch"
        || name == "minecraft:redstone_torch"
        || name == "minecraft:copper_torch";
}

fn sup_is_wall_torch_name(name: const u8[:]) -> bool {
    return name == "minecraft:wall_torch"
        || name == "minecraft:soul_wall_torch"
        || name == "minecraft:redstone_wall_torch"
        || name == "minecraft:copper_wall_torch";
}

fn sup_ascending_rail_offset(st: const u8[:]) -> i32, i32, bool {
    if sup_str_has_sub(st, "shape=ascending_east") { return 1, 0, true; }
    if sup_str_has_sub(st, "shape=ascending_west") { return -1, 0, true; }
    if sup_str_has_sub(st, "shape=ascending_north") { return 0, -1, true; }
    if sup_str_has_sub(st, "shape=ascending_south") { return 0, 1, true; }
    return 0, 0, false;
}

// Evaluates Java 26.3 BlockBehaviour.canSurvive for an existing or candidate block state
// at (dim, x, y, z). Covers:
// - Torches & wall torches (standard, soul, redstone, copper)
// - Rails (regular, powered, detector, activator — including ascending slope side support)
// - Carpets (all wool carpets, moss_carpet, pale_moss_carpet)
// - Signs (standing, wall, ceiling hanging, wall hanging)
// - Banners (standing, wall)
// - Redstone dust (redstone_wire), repeaters, comparators
// - Buttons & levers (floor, ceiling, wall)
// - Ladders (wall full side support)
// - Crops, saplings, flowers/foliage/double plants, sugar cane, cactus
// - Snow layers (rejecting ice, packed_ice, barrier; allowing honey_block, mud, soul_sand, sturdy top)
fn can_survive_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) -> bool {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y || y > max_y { return false; }
    if blocks::is_air_like(state) { return true; }

    g_sup_surv_name.clear();
    blocks::append_name(state, g_sup_surv_name);
    let below = if y > min_y { get_block_dim(w, dim, x, y - 1, z) } else { blocks::AIR };
    let above = if y < max_y { get_block_dim(w, dim, x, y + 1, z) } else { blocks::AIR };

    // 1. Floor torches -> center top support below
    if sup_is_torch_name(g_sup_surv_name) {
        return y > min_y && is_center_top_support(below);
    }

    // 2. Wall torches -> sturdy side support behind facing
    if sup_is_wall_torch_name(g_sup_surv_name) {
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        let fdx, fdz, ok_f = state_facing_xz(g_sup_surv_state);
        if !ok_f { return false; }
        let sup = wsup_get_block_offset_dim(w, dim, x, y, z, -fdx, 0, -fdz);
        return wsup_is_sturdy_side_support(sup, wsup_dir_from_xz(fdx, fdz));
    }

    // 3. Rails -> sturdy top support below + ascending slope side sturdy top support
    if sup_is_rail_name(g_sup_surv_name) {
        if y <= min_y || !is_sturdy_top_support(below) { return false; }
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        let adx, adz, is_asc = sup_ascending_rail_offset(g_sup_surv_state);
        if is_asc {
            let slope_sup = wsup_get_block_offset_dim(w, dim, x, y, z, adx, 0, adz);
            return is_sturdy_top_support(slope_sup);
        }
        return true;
    }

    // 4. Carpets -> Java CarpetBlock.canSurvive: !level.isEmptyBlock(below)
    if sup_str_ends_with(g_sup_surv_name, "_carpet") {
        return y > min_y && !blocks::is_air_like(below);
    }

    // 5. Signs & Banners (wall hanging, ceiling hanging, wall, standing)
    if sup_str_ends_with(g_sup_surv_name, "_wall_hanging_sign") {
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        let fdx, fdz, ok_f = state_facing_xz(g_sup_surv_state);
        if !ok_f { return false; }
        let s1 = wsup_get_block_offset_dim(w, dim, x, y, z, fdz, 0, fdx);
        let s2 = wsup_get_block_offset_dim(w, dim, x, y, z, -fdz, 0, -fdx);
        return blocks::is_solid(s1) || blocks::is_solid(s2);
    }
    if sup_str_ends_with(g_sup_surv_name, "_hanging_sign") {
        return y < max_y && is_center_bottom_support(above);
    }
    if sup_str_ends_with(g_sup_surv_name, "_wall_sign") || sup_str_ends_with(g_sup_surv_name, "_wall_banner") {
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        let fdx, fdz, ok_f = state_facing_xz(g_sup_surv_state);
        if !ok_f { return false; }
        let sup = wsup_get_block_offset_dim(w, dim, x, y, z, -fdx, 0, -fdz);
        return blocks::is_solid(sup);
    }
    if sup_str_ends_with(g_sup_surv_name, "_sign") || sup_str_ends_with(g_sup_surv_name, "_banner") {
        return y > min_y && blocks::is_solid(below);
    }

    // 6. Redstone dust, repeaters, comparators -> sturdy top support below
    if g_sup_surv_name == "minecraft:redstone_wire" || g_sup_surv_name == "minecraft:repeater"
        || g_sup_surv_name == "minecraft:comparator" {
        return y > min_y && is_sturdy_top_support(below);
    }

    // 7. Buttons & levers -> sturdy face matching face=floor / face=ceiling / face=wall
    if g_sup_surv_name == "minecraft:lever" || sup_str_ends_with(g_sup_surv_name, "_button") {
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        if sup_str_has_sub(g_sup_surv_state, "face=floor") {
            return y > min_y && is_sturdy_top_support(below);
        }
        if sup_str_has_sub(g_sup_surv_state, "face=ceiling") {
            return y < max_y && is_sturdy_bottom_support(above);
        }
        let fdx, fdz, ok_f = state_facing_xz(g_sup_surv_state);
        if !ok_f { return false; }
        let sup = wsup_get_block_offset_dim(w, dim, x, y, z, -fdx, 0, -fdz);
        return wsup_is_sturdy_side_support(sup, wsup_dir_from_xz(fdx, fdz));
    }

    // 8. Ladders -> sturdy side support behind facing
    if g_sup_surv_name == "minecraft:ladder" {
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        let fdx, fdz, ok_f = state_facing_xz(g_sup_surv_state);
        if !ok_f { return false; }
        let sup = wsup_get_block_offset_dim(w, dim, x, y, z, -fdx, 0, -fdz);
        return wsup_is_sturdy_side_support(sup, wsup_dir_from_xz(fdx, fdz));
    }

    // 9. Crops -> farmland below (pitcher_crop upper half requires pitcher_crop lower half below)
    if is_crop_block_name(g_sup_surv_name) {
        if y <= min_y { return false; }
        if g_sup_surv_name == "minecraft:pitcher_crop" {
            g_sup_surv_state.clear();
            blocks::append_canonical_state(state, g_sup_surv_state);
            if sup_str_has_sub(g_sup_surv_state, "half=upper") {
                g_sup_surv_nb_name.clear();
                blocks::append_name(below, g_sup_surv_nb_name);
                if g_sup_surv_nb_name != g_sup_surv_name { return false; }
                g_sup_surv_nb_state.clear();
                blocks::append_canonical_state(below, g_sup_surv_nb_state);
                return sup_str_has_sub(g_sup_surv_nb_state, "half=lower");
            }
        }
        return is_farmland_block(below);
    }

    // 10. Saplings & azaleas -> valid soil below
    if is_sapling_or_azalea_name(g_sup_surv_name) {
        return y > min_y && is_valid_soil_block(below);
    }

    // 11. Sugar cane -> sugar cane below OR (valid non-farmland soil/sand adjacent to water/frosted_ice)
    if g_sup_surv_name == "minecraft:sugar_cane" {
        if y <= min_y { return false; }
        if is_sugar_cane_block(below) { return true; }
        let soil_ok = (is_valid_soil_block(below) && !is_farmland_block(below))
            || below == blocks::SAND
            || below == blocks::RED_SAND;
        if !soil_ok { return false; }
        let dx4: i32[4] = [-1, 1, 0, 0];
        let dz4: i32[4] = [0, 0, -1, 1];
        for d in 4 {
            let nb = wsup_get_block_offset_dim(w, dim, x, y - 1, z, dx4[d], 0, dz4[d]);
            if is_water_state(nb) { return true; }
            g_sup_surv_nb_name.clear();
            blocks::append_name(nb, g_sup_surv_nb_name);
            if g_sup_surv_nb_name == "minecraft:frosted_ice" { return true; }
        }
        return false;
    }

    // 12. Cactus -> #sand/cactus below, non-fluid above, AND no solid/lava/cactus horizontal neighbor
    if g_sup_surv_name == "minecraft:cactus" {
        if y <= min_y { return false; }
        if y < max_y && blocks::is_fluid(above) { return false; }
        var base_ok = below == blocks::SAND || below == blocks::RED_SAND || is_cactus_block(below);
        if !base_ok {
            g_sup_surv_nb_name.clear();
            blocks::append_name(below, g_sup_surv_nb_name);
            base_ok = g_sup_surv_nb_name == "minecraft:suspicious_sand";
        }
        if !base_ok { return false; }
        let dx4: i32[4] = [-1, 1, 0, 0];
        let dz4: i32[4] = [0, 0, -1, 1];
        for d in 4 {
            let nb = wsup_get_block_offset_dim(w, dim, x, y, z, dx4[d], 0, dz4[d]);
            if blocks::is_solid(nb) || is_lava_state(nb) || is_cactus_block(nb) {
                return false;
            }
        }
        return true;
    }

    // 13. Flowers, grasses, ferns, bushes, double plants
    if g_sup_surv_name == "minecraft:wither_rose" {
        if y <= min_y { return false; }
        if is_valid_soil_block(below) || below == blocks::NETHERRACK || below == blocks::SOUL_SAND { return true; }
        g_sup_surv_nb_name.clear();
        blocks::append_name(below, g_sup_surv_nb_name);
        return g_sup_surv_nb_name == "minecraft:soul_soil";
    }
    if g_sup_surv_name == "minecraft:dead_bush" || g_sup_surv_name == "minecraft:short_dry_grass"
        || g_sup_surv_name == "minecraft:tall_dry_grass" {
        if y <= min_y { return false; }
        if below == blocks::SAND || below == blocks::RED_SAND || is_valid_soil_block(below) { return true; }
        g_sup_surv_nb_name.clear();
        blocks::append_name(below, g_sup_surv_nb_name);
        return is_terracotta_name(g_sup_surv_nb_name);
    }
    if is_plant_ground_name(g_sup_surv_name) {
        if y <= min_y { return false; }
        if blocks::is_double_plant(state) {
            g_sup_surv_state.clear();
            blocks::append_canonical_state(state, g_sup_surv_state);
            if sup_str_has_sub(g_sup_surv_state, "half=upper") {
                g_sup_surv_nb_name.clear();
                blocks::append_name(below, g_sup_surv_nb_name);
                if g_sup_surv_nb_name != g_sup_surv_name { return false; }
                g_sup_surv_nb_state.clear();
                blocks::append_canonical_state(below, g_sup_surv_nb_state);
                return sup_str_has_sub(g_sup_surv_nb_state, "half=lower");
            }
        }
        return is_valid_soil_block(below);
    }

    // 14. Snow layers -> sturdy top support below (plus honey_block/mud/soul_sand; rejects ice/packed_ice/barrier)
    if g_sup_surv_name == "minecraft:snow" {
        if y <= min_y { return false; }
        if below == blocks::ICE { return false; }
        g_sup_surv_nb_name.clear();
        blocks::append_name(below, g_sup_surv_nb_name);
        if g_sup_surv_nb_name == "minecraft:packed_ice" || g_sup_surv_nb_name == "minecraft:barrier" { return false; }
        if g_sup_surv_nb_name == "minecraft:honey_block" || g_sup_surv_nb_name == "minecraft:mud"
            || below == blocks::SOUL_SAND {
            return true;
        }
        return is_sturdy_top_support(below);
    }

    // 15. Fire & Soul Fire -> soul_fire requires soul_sand/soul_soil; fire requires sturdy top below or any flammable neighbor
    if g_sup_surv_name == "minecraft:soul_fire" {
        if y <= min_y { return false; }
        if below == blocks::SOUL_SAND { return true; }
        g_sup_surv_nb_name.clear();
        blocks::append_name(below, g_sup_surv_nb_name);
        return g_sup_surv_nb_name == "minecraft:soul_soil";
    }
    if g_sup_surv_name == "minecraft:fire" {
        if y > min_y && is_sturdy_top_support(below) { return true; }
        let order = neighbor_update_order();
        for d in 6 {
            let nx, ny, nz, ok_off = wsup_offset_xyz(x, y, z, order[d].dx, order[d].dy, order[d].dz);
            if !ok_off { continue; }
            let nb, ok_nb = get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if ok_nb && fire::is_flammable(nb) { return true; }
        }
        return false;
    }

    // 16. Nether Portal -> requires obsidian or nether_portal on both vertical and axis-aligned horizontal neighbors
    if g_sup_surv_name == "minecraft:nether_portal" {
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        let axis_z = sup_str_has_sub(g_sup_surv_state, "axis=z");
        let n1 = if axis_z {
            wsup_get_block_offset_dim(w, dim, x, y, z, 0, 0, -1)
        } else {
            wsup_get_block_offset_dim(w, dim, x, y, z, -1, 0, 0)
        };
        let n2 = if axis_z {
            wsup_get_block_offset_dim(w, dim, x, y, z, 0, 0, 1)
        } else {
            wsup_get_block_offset_dim(w, dim, x, y, z, 1, 0, 0)
        };
        return sup_is_portal_frame_or_portal(below)
            && sup_is_portal_frame_or_portal(above)
            && sup_is_portal_frame_or_portal(n1)
            && sup_is_portal_frame_or_portal(n2);
    }

    // 17. Frogspawn -> water source below (Vanilla FrogspawnBlock.mayPlaceOn)
    if g_sup_surv_name == "minecraft:frogspawn" {
        return y > min_y && below == blocks::WATER;
    }

    // 18. Multiface blocks (glow_lichen, sculk_vein) -> at least one active face backed by a sturdy face
    if g_sup_surv_name == "minecraft:glow_lichen" || g_sup_surv_name == "minecraft:sculk_vein" {
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        if sup_str_has_sub(g_sup_surv_state, "down=true") && y > min_y && is_sturdy_top_support(below) { return true; }
        if sup_str_has_sub(g_sup_surv_state, "up=true") && y < max_y && is_sturdy_bottom_support(above) { return true; }
        if sup_str_has_sub(g_sup_surv_state, "north=true")
            && wsup_is_sturdy_side_support(wsup_get_block_offset_dim(w, dim, x, y, z, 0, 0, -1), NEIGHBOR_DIR_SOUTH) {
            return true;
        }
        if sup_str_has_sub(g_sup_surv_state, "south=true")
            && wsup_is_sturdy_side_support(wsup_get_block_offset_dim(w, dim, x, y, z, 0, 0, 1), NEIGHBOR_DIR_NORTH) {
            return true;
        }
        if sup_str_has_sub(g_sup_surv_state, "west=true")
            && wsup_is_sturdy_side_support(wsup_get_block_offset_dim(w, dim, x, y, z, -1, 0, 0), NEIGHBOR_DIR_EAST) {
            return true;
        }
        if sup_str_has_sub(g_sup_surv_state, "east=true")
            && wsup_is_sturdy_side_support(wsup_get_block_offset_dim(w, dim, x, y, z, 1, 0, 0), NEIGHBOR_DIR_WEST) {
            return true;
        }
        return false;
    }

    // 19. Amethyst buds & clusters -> 6-way facing attachment face must be sturdy
    if sup_is_amethyst_bud_name(g_sup_surv_name) {
        g_sup_surv_state.clear();
        blocks::append_canonical_state(state, g_sup_surv_state);
        let facing, ok_f = neighbor_dir_from_state(g_sup_surv_state);
        if !ok_f { return false; }
        if facing == NEIGHBOR_DIR_UP { return y > min_y && is_sturdy_top_support(below); }
        if facing == NEIGHBOR_DIR_DOWN { return y < max_y && is_sturdy_bottom_support(above); }
        let att = neighbor_dir_opposite(facing);
        let order = neighbor_update_order();
        for d in 6 {
            if order[d].dir == att {
                let sup = wsup_get_block_offset_dim(w, dim, x, y, z, order[d].dx, order[d].dy, order[d].dz);
                return wsup_is_sturdy_side_support(sup, facing);
            }
        }
        return false;
    }

    // Fallback to shared survival support validation (`for_placement = false`) so already-placed
    // lily pads, doors, beds, lanterns, pressure plates, vines, mushrooms, nether wart, and bamboo
    // do not fail placement-only occupancy checks (`is_air_like` / `is_replaceable`).
    return can_support_block_dim(w, dim, x, y, z, state, -1, false);
}

fn sup_is_portal_frame_or_portal(id: u16) -> bool {
    if id == blocks::OBSIDIAN { return true; }
    if blocks::is_air_like(id) { return false; }
    g_sup_portal_name.clear();
    blocks::append_name(id, g_sup_portal_name);
    return g_sup_portal_name == "minecraft:nether_portal";
}

fn sup_is_amethyst_bud_name(name: const u8[:]) -> bool {
    return name == "minecraft:small_amethyst_bud"
        || name == "minecraft:medium_amethyst_bud"
        || name == "minecraft:large_amethyst_bud"
        || name == "minecraft:amethyst_cluster";
}

// Vanilla BlockBehaviour.updateShape directional filter: returns true only when a neighbor
// changing in `changed_dir` (relative to the block at `(nx, ny, nz)`) can affect this
// block's support/survival, preventing unrelated neighbor edits from popping attached blocks.
fn sup_depends_on_changed_dir(state: u16, changed_dir: u8) -> bool {
    if blocks::is_air_like(state) { return false; }
    g_sup_dep_name.clear();
    blocks::append_name(state, g_sup_dep_name);

    // Wall-mounted single-face blocks (attachment is opposite of facing)
    if sup_is_wall_torch_name(g_sup_dep_name)
        || sup_str_ends_with(g_sup_dep_name, "_wall_banner")
        || sup_str_ends_with(g_sup_dep_name, "_wall_sign")
        || g_sup_dep_name == "minecraft:ladder"
        || sup_is_amethyst_bud_name(g_sup_dep_name) {
        g_sup_dep_state.clear();
        blocks::append_canonical_state(state, g_sup_dep_state);
        let facing, ok_f = neighbor_dir_from_state(g_sup_dep_state);
        if !ok_f { return true; }
        return changed_dir == neighbor_dir_opposite(facing);
    }

    // Wall hanging signs attach to either perpendicular horizontal axis
    if sup_str_ends_with(g_sup_dep_name, "_wall_hanging_sign") {
        g_sup_dep_state.clear();
        blocks::append_canonical_state(state, g_sup_dep_state);
        let facing, ok_f = neighbor_dir_from_state(g_sup_dep_state);
        if !ok_f { return true; }
        if facing == NEIGHBOR_DIR_NORTH || facing == NEIGHBOR_DIR_SOUTH {
            return changed_dir == NEIGHBOR_DIR_WEST || changed_dir == NEIGHBOR_DIR_EAST;
        }
        return changed_dir == NEIGHBOR_DIR_NORTH || changed_dir == NEIGHBOR_DIR_SOUTH;
    }

    // Ceiling hanging signs
    if sup_str_ends_with(g_sup_dep_name, "_hanging_sign") {
        return changed_dir == NEIGHBOR_DIR_UP;
    }

    // Lanterns (hanging=true -> UP, hanging=false -> DOWN); exclude full-cube sea_lantern / jack_o_lantern
    if (g_sup_dep_name == "minecraft:lantern" || g_sup_dep_name == "minecraft:soul_lantern"
        || sup_str_ends_with(g_sup_dep_name, "_lantern"))
        && g_sup_dep_name != "minecraft:sea_lantern"
        && g_sup_dep_name != "minecraft:jack_o_lantern" {
        g_sup_dep_state.clear();
        blocks::append_canonical_state(state, g_sup_dep_state);
        return if sup_str_has_sub(g_sup_dep_state, "hanging=true") { changed_dir == NEIGHBOR_DIR_UP } else { changed_dir == NEIGHBOR_DIR_DOWN };
    }

    // Buttons & levers (face=floor / ceiling / wall)
    if g_sup_dep_name == "minecraft:lever" || sup_str_ends_with(g_sup_dep_name, "_button") {
        g_sup_dep_state.clear();
        blocks::append_canonical_state(state, g_sup_dep_state);
        if sup_str_has_sub(g_sup_dep_state, "face=floor") { return changed_dir == NEIGHBOR_DIR_DOWN; }
        if sup_str_has_sub(g_sup_dep_state, "face=ceiling") { return changed_dir == NEIGHBOR_DIR_UP; }
        let facing, ok_f = neighbor_dir_from_state(g_sup_dep_state);
        if !ok_f { return true; }
        return changed_dir == neighbor_dir_opposite(facing);
    }

    // Rails (DOWN + ascending slope side)
    if sup_is_rail_name(g_sup_dep_name) {
        if changed_dir == NEIGHBOR_DIR_DOWN { return true; }
        g_sup_dep_state.clear();
        blocks::append_canonical_state(state, g_sup_dep_state);
        if sup_str_has_sub(g_sup_dep_state, "shape=ascending_east") { return changed_dir == NEIGHBOR_DIR_EAST; }
        if sup_str_has_sub(g_sup_dep_state, "shape=ascending_west") { return changed_dir == NEIGHBOR_DIR_WEST; }
        if sup_str_has_sub(g_sup_dep_state, "shape=ascending_north") { return changed_dir == NEIGHBOR_DIR_NORTH; }
        if sup_str_has_sub(g_sup_dep_state, "shape=ascending_south") { return changed_dir == NEIGHBOR_DIR_SOUTH; }
        return false;
    }

    // Doors (upper depends on DOWN; lower depends on DOWN and UP)
    if sup_str_ends_with(g_sup_dep_name, "_door") && !sup_str_ends_with(g_sup_dep_name, "_trapdoor") {
        g_sup_dep_state.clear();
        blocks::append_canonical_state(state, g_sup_dep_state);
        if sup_str_has_sub(g_sup_dep_state, "half=upper") {
            return changed_dir == NEIGHBOR_DIR_DOWN;
        }
        return changed_dir == NEIGHBOR_DIR_DOWN || changed_dir == NEIGHBOR_DIR_UP;
    }

    // Beds (each half depends only on its paired partner half direction)
    if sup_str_ends_with(g_sup_dep_name, "_bed") {
        g_sup_dep_state.clear();
        blocks::append_canonical_state(state, g_sup_dep_state);
        let facing, ok_f = neighbor_dir_from_state(g_sup_dep_state);
        if !ok_f { return false; }
        if sup_str_has_sub(g_sup_dep_state, "part=foot") {
            return changed_dir == facing;
        }
        if sup_str_has_sub(g_sup_dep_state, "part=head") {
            return changed_dir == neighbor_dir_opposite(facing);
        }
        return false;
    }

    // Floor-attached blocks (only DOWN neighbor changes trigger survival pop)
    if sup_is_torch_name(g_sup_dep_name)
        || sup_str_ends_with(g_sup_dep_name, "_banner")
        || sup_str_ends_with(g_sup_dep_name, "_sign")
        || sup_str_ends_with(g_sup_dep_name, "_pressure_plate")
        || sup_str_ends_with(g_sup_dep_name, "_carpet")
        || g_sup_dep_name == "minecraft:redstone_wire"
        || g_sup_dep_name == "minecraft:repeater"
        || g_sup_dep_name == "minecraft:comparator"
        || g_sup_dep_name == "minecraft:snow"
        || g_sup_dep_name == "minecraft:soul_fire"
        || g_sup_dep_name == "minecraft:frogspawn"
        || g_sup_dep_name == "minecraft:lily_pad"
        || is_crop_block_name(g_sup_dep_name)
        || is_sapling_or_azalea_name(g_sup_dep_name) {
        return changed_dir == NEIGHBOR_DIR_DOWN;
    }

    // Nether portal depends only on DOWN, UP, and its axis-aligned horizontal neighbors
    if g_sup_dep_name == "minecraft:nether_portal" {
        if changed_dir == NEIGHBOR_DIR_DOWN || changed_dir == NEIGHBOR_DIR_UP { return true; }
        g_sup_dep_state.clear();
        blocks::append_canonical_state(state, g_sup_dep_state);
        if sup_str_has_sub(g_sup_dep_state, "axis=z") {
            return changed_dir == NEIGHBOR_DIR_NORTH || changed_dir == NEIGHBOR_DIR_SOUTH;
        }
        return changed_dir == NEIGHBOR_DIR_WEST || changed_dir == NEIGHBOR_DIR_EAST;
    }

    // Cactus depends on DOWN, UP (fluid above), and horizontal neighbors
    if g_sup_dep_name == "minecraft:cactus" {
        return true;
    }

    return true;
}

fn can_survive(w: World&, x: i32, y: i32, z: i32, state: u16) -> bool {
    return can_survive_dim(w, DIM_OVERWORLD, x, y, z, state);
}

// Evaluates immediate neighbors of (x, y, z) in exact vanilla WEST, EAST, DOWN, UP, NORTH, SOUTH
// order and appends any neighbor whose block can no longer survive into `out_unsupported`.
fn find_unsupported_neighbors_dim(
    w:               World&,
    dim:             i32,
    x:               i32,
    y:               i32,
    z:               i32,
    out_unsupported: NeighborPos[>..]&,
) -> i32 {
    let order = neighbor_update_order();
    var count: i32 = 0;
    for i in 6 {
        let off = order[i];
        let nx, ny, nz, ok_off = wsup_offset_xyz(x, y, z, off.dx, off.dy, off.dz);
        if !ok_off { continue; }
        let nb, ok = get_block_if_loaded_dim(w, dim, nx, ny, nz);
        if !ok || blocks::is_air_like(nb) { continue; }
        let changed_from_nb = neighbor_dir_opposite(off.dir);
        if !sup_depends_on_changed_dir(nb, changed_from_nb) { continue; }
        if !can_survive_dim(w, dim, nx, ny, nz, nb) {
            out_unsupported.push(NeighborPos { dim: dim, x: nx, y: ny, z: nz, dir: off.dir });
            count++;
        }
    }
    return count;
}

// Cascades survival breaks starting from a changed block at (dim, x, y, z),
// visiting neighbors in exact vanilla WEST, EAST, DOWN, UP, NORTH, SOUTH order.
// Returns total count of unsupported blocks broken (set to blocks::AIR).
fn break_unsupported_neighbors_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, max_breaks: i32) -> i32 {
    let limit = if max_breaks > 0 { max_breaks } else { 512 };
    g_sup_break_queue.clear();
    g_sup_break_queue.push(NeighborPos { dim: dim, x: x, y: y, z: z, dir: 0 });
    var head:   i64 = 0;
    var broken: i32 = 0;
    let order = neighbor_update_order();

    while head < g_sup_break_queue.len && broken < limit {
        let src = g_sup_break_queue[head];
        head++;
        for i in 6 {
            if broken >= limit { break; }
            let off = order[i];
            let nx, ny, nz, ok_off = wsup_offset_xyz(src.x, src.y, src.z, off.dx, off.dy, off.dz);
            if !ok_off { continue; }
            let nb, ok = get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if !ok || blocks::is_air_like(nb) { continue; }
            let changed_from_nb = neighbor_dir_opposite(off.dir);
            if !sup_depends_on_changed_dir(nb, changed_from_nb) { continue; }
            if !can_survive_dim(w, dim, nx, ny, nz, nb) {
                let _ = set_block_dim_raw(w, dim, nx, ny, nz, blocks::AIR);
                let _ = trigger_adjacent_observers_dim(w, dim, nx, ny, nz);
                broken++;
                g_sup_break_queue.push(NeighborPos { dim: dim, x: nx, y: ny, z: nz, dir: off.dir });
            }
        }
    }
    return broken;
}

fn break_unsupported_neighbors(w: World&, x: i32, y: i32, z: i32, max_breaks: i32) -> i32 {
    return break_unsupported_neighbors_dim(w, DIM_OVERWORLD, x, y, z, max_breaks);
}

struct PendingSupportCheck {
    dim:         i32  = 0,
    x:           i32  = 0,
    y:           i32  = 0,
    z:           i32  = 0,
    cactus_only: bool = false,
}

var g_pending_support_checks: PendingSupportCheck[>..<] = [];
var g_sup_pending_copy:       PendingSupportCheck[>..]  = [];

fn queue_support_check_dim(dim: i32, x: i32, y: i32, z: i32, cactus_only: bool) {
    for i in g_pending_support_checks.len {
        let cur = g_pending_support_checks[i];
        if cur.dim == dim && cur.x == x && cur.y == y && cur.z == z {
            if !cactus_only {
                g_pending_support_checks[i].cactus_only = false;
            }
            return;
        }
    }
    if g_pending_support_checks.len < 4096 {
        g_pending_support_checks.push(PendingSupportCheck {
            dim:         dim,
            x:           x,
            y:           y,
            z:           z,
            cactus_only: cactus_only,
        });
    }
}

fn process_pending_support_checks(w: World&) -> i32 {
    if g_pending_support_checks.len == 0 { return 0; }
    g_sup_pending_copy.clear();
    for c in g_pending_support_checks { g_sup_pending_copy.push(c); }
    g_pending_support_checks.clear();
    var total: i32 = 0;
    for idx in g_sup_pending_copy.len {
        let c = g_sup_pending_copy[idx];
        if c.cactus_only {
            let order = neighbor_update_order();
            for i in 6 {
                let off = order[i];
                let nx, ny, nz, ok_off = wsup_offset_xyz(c.x, c.y, c.z, off.dx, off.dy, off.dz);
                if !ok_off { continue; }
                let nb, ok = get_block_if_loaded_dim(w, c.dim, nx, ny, nz);
                if ok && is_cactus_block(nb) && !can_survive_dim(w, c.dim, nx, ny, nz, nb) {
                    let _ = set_block_dim_raw(w, c.dim, nx, ny, nz, blocks::AIR);
                    let _ = trigger_adjacent_observers_dim(w, c.dim, nx, ny, nz);
                    total++;
                    total += break_unsupported_neighbors_dim(w, c.dim, nx, ny, nz, 512);
                }
            }
        } else {
            total += break_unsupported_neighbors_dim(w, c.dim, c.x, c.y, c.z, 512);
        }
    }
    return total;
}
