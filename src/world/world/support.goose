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
import world.world.types;
import world.world.scheduler;
import world.world.chunks;

// ============================================================================
// Vanilla Java 26.3 Neighbor-Update Direction Order
// (net.minecraft.world.level.redstone.NeighborUpdater.UPDATE_ORDER)
// ============================================================================
import world.world.support_predicates;
import world.world.support_place;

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
        let nx = x + off.dx;
        let ny = y + off.dy;
        let nz = z + off.dz;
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
    var name: u8[>..] = [];
    blocks::append_name(state, name);
    return name == "minecraft:observer";
}

fn observer_is_powered(state: u16) -> bool {
    var st: u8[>..] = [];
    blocks::append_canonical_state(state, st);
    return sup_str_has_sub(st, "powered=true");
}

// Checks all 6 neighbors around (bx, by, bz) in vanilla WEST, EAST, DOWN, UP, NORTH, SOUTH
// order and schedules a 2-tick TICK_KIND_REDSTONE pulse for any loaded unpowered observer
// whose facing points directly at (bx, by, bz).
fn trigger_adjacent_observers_dim(w: World&, dim: i32, bx: i32, by: i32, bz: i32) -> i32 {
    let order = neighbor_update_order();
    var triggered: i32 = 0;
    for i in 6 {
        let off = order[i];
        let ox = bx + off.dx;
        let oy = by + off.dy;
        let oz = bz + off.dz;
        let ob, ok = get_block_if_loaded_dim(w, dim, ox, oy, oz);
        if !ok || !is_observer_block(ob) { continue; }
        var st: u8[>..] = [];
        blocks::append_canonical_state(ob, st);
        let facing, ok_f = neighbor_dir_from_state(st);
        if !ok_f { continue; }
        // Observer at (bx + off) watches (bx, by, bz) iff facing == opposite(off.dir).
        if facing == neighbor_dir_opposite(off.dir) && !sup_str_has_sub(st, "powered=true") {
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
    var st: u8[>..] = [];
    blocks::append_canonical_state(cur, st);
    let facing, ok_f = neighbor_dir_from_state(st);
    if !ok_f { return false; }
    let was_powered = sup_str_has_sub(st, "powered=true");

    var next_str: u8[>..] = [];
    if was_powered {
        format(next_str, "minecraft:observer[facing=", neighbor_dir_name(facing), ",powered=false]");
    } else {
        format(next_str, "minecraft:observer[facing=", neighbor_dir_name(facing), ",powered=true]");
    }
    let next_id = blocks::id_by_state_str(next_str);
    if next_id < 0 { return false; }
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
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return false; }
    if blocks::is_air_like(state) { return true; }

    var name: u8[>..] = [];
    blocks::append_name(state, name);
    let below = if y > chunk::MIN_Y { get_block_dim(w, dim, x, y - 1, z) } else { blocks::AIR };
    let above = if y < chunk::MAX_Y { get_block_dim(w, dim, x, y + 1, z) } else { blocks::AIR };

    // 1. Floor torches -> center top support below
    if sup_is_torch_name(name) {
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 2. Wall torches -> full side support behind facing
    if sup_is_wall_torch_name(name) {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 3. Rails -> sturdy top support below + ascending slope side sturdy top support
    if sup_is_rail_name(name) {
        if y <= chunk::MIN_Y || !is_sturdy_top_support(below) { return false; }
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let adx, adz, is_asc = sup_ascending_rail_offset(st);
        if is_asc {
            let slope_sup = get_block_dim(w, dim, x + adx, y, z + adz);
            return is_sturdy_top_support(slope_sup);
        }
        return true;
    }

    // 4. Carpets -> Java CarpetBlock.canSurvive: !level.isEmptyBlock(below)
    if sup_str_ends_with(name, "_carpet") {
        return y > chunk::MIN_Y && !blocks::is_air_like(below);
    }

    // 5. Signs & Banners (wall hanging, ceiling hanging, wall, standing)
    if sup_str_ends_with(name, "_wall_hanging_sign") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let s1 = get_block_dim(w, dim, x + fdz, y, z + fdx);
        let s2 = get_block_dim(w, dim, x - fdz, y, z - fdx);
        return blocks::is_solid(s1) || blocks::is_solid(s2);
    }
    if sup_str_ends_with(name, "_hanging_sign") {
        return y < chunk::MAX_Y && is_center_bottom_support(above);
    }
    if sup_str_ends_with(name, "_wall_sign") || sup_str_ends_with(name, "_wall_banner") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return blocks::is_solid(sup);
    }
    if sup_str_ends_with(name, "_sign") || sup_str_ends_with(name, "_banner") {
        return y > chunk::MIN_Y && blocks::is_solid(below);
    }

    // 6. Redstone dust, repeaters, comparators -> sturdy top support below
    if name == "minecraft:redstone_wire" || name == "minecraft:repeater" || name == "minecraft:comparator" {
        return y > chunk::MIN_Y && is_sturdy_top_support(below);
    }

    // 7. Buttons & levers -> sturdy face matching face=floor / face=ceiling / face=wall
    if name == "minecraft:lever" || sup_str_ends_with(name, "_button") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        if sup_str_has_sub(st, "face=floor") {
            return y > chunk::MIN_Y && is_sturdy_top_support(below);
        }
        if sup_str_has_sub(st, "face=ceiling") {
            return y < chunk::MAX_Y && is_sturdy_bottom_support(above);
        }
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 8. Ladders -> full sturdy side support behind facing
    if name == "minecraft:ladder" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 9. Crops -> farmland below
    if is_crop_block_name(name) {
        return y > chunk::MIN_Y && is_farmland_block(below);
    }

    // 10. Saplings & azaleas -> valid soil below
    if is_sapling_or_azalea_name(name) {
        return y > chunk::MIN_Y && is_valid_soil_block(below);
    }

    // 11. Sugar cane -> sugar cane below OR (valid non-farmland soil/sand adjacent to water/frosted_ice)
    if name == "minecraft:sugar_cane" {
        if y <= chunk::MIN_Y { return false; }
        if is_sugar_cane_block(below) { return true; }
        let soil_ok = (is_valid_soil_block(below) && !is_farmland_block(below))
            || below == blocks::SAND
            || below == blocks::RED_SAND;
        if !soil_ok { return false; }
        let dx4: i32[4] = [-1, 1, 0, 0];
        let dz4: i32[4] = [0, 0, -1, 1];
        for d in 4 {
            let nb = get_block_dim(w, dim, x + dx4[d], y - 1, z + dz4[d]);
            if is_water_state(nb) { return true; }
            var nname: u8[>..] = [];
            blocks::append_name(nb, nname);
            if nname == "minecraft:frosted_ice" { return true; }
        }
        return false;
    }

    // 12. Cactus -> sand/red_sand/cactus below AND no solid/lava/cactus horizontal neighbor
    if name == "minecraft:cactus" {
        if y <= chunk::MIN_Y { return false; }
        if below != blocks::SAND && below != blocks::RED_SAND && !is_cactus_block(below) {
            return false;
        }
        let dx4: i32[4] = [-1, 1, 0, 0];
        let dz4: i32[4] = [0, 0, -1, 1];
        for d in 4 {
            let nb = get_block_dim(w, dim, x + dx4[d], y, z + dz4[d]);
            if blocks::is_solid(nb) || is_lava_state(nb) || is_cactus_block(nb) {
                return false;
            }
        }
        return true;
    }

    // 13. Flowers, grasses, ferns, bushes, double plants
    if name == "minecraft:wither_rose" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::NETHERRACK || below == blocks::SOUL_SAND { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:soul_soil";
    }
    if name == "minecraft:dead_bush" || name == "minecraft:short_dry_grass" || name == "minecraft:tall_dry_grass" {
        if y <= chunk::MIN_Y { return false; }
        if below == blocks::SAND || below == blocks::RED_SAND || is_valid_soil_block(below) { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return is_terracotta_name(bname);
    }
    if is_plant_ground_name(name) {
        if y <= chunk::MIN_Y { return false; }
        if blocks::is_double_plant(state) {
            var st: u8[>..] = [];
            blocks::append_canonical_state(state, st);
            if sup_str_has_sub(st, "half=upper") {
                var bname: u8[>..] = [];
                blocks::append_name(below, bname);
                if bname != name { return false; }
                var bst: u8[>..] = [];
                blocks::append_canonical_state(below, bst);
                return sup_str_has_sub(bst, "half=lower");
            }
        }
        return is_valid_soil_block(below);
    }

    // 14. Snow layers -> sturdy top support below (plus honey_block/mud/soul_sand; rejects ice/packed_ice/barrier)
    if name == "minecraft:snow" {
        if y <= chunk::MIN_Y { return false; }
        if below == blocks::ICE { return false; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        if bname == "minecraft:packed_ice" || bname == "minecraft:barrier" { return false; }
        if bname == "minecraft:honey_block" || bname == "minecraft:mud" || below == blocks::SOUL_SAND {
            return true;
        }
        return is_sturdy_top_support(below);
    }

    // 15. Fire & Soul Fire -> sturdy top support below (soul_fire requires soul_sand/soul_soil)
    if name == "minecraft:soul_fire" {
        if y <= chunk::MIN_Y { return false; }
        if below == blocks::SOUL_SAND { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:soul_soil";
    }
    if name == "minecraft:fire" {
        return y > chunk::MIN_Y && is_sturdy_top_support(below);
    }

    // 16. Nether Portal -> requires obsidian or nether_portal on both vertical and axis-aligned horizontal neighbors
    if name == "minecraft:nether_portal" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let axis_z = sup_str_has_sub(st, "axis=z");
        let n1 = if axis_z { get_block_dim(w, dim, x, y, z - 1) } else { get_block_dim(w, dim, x - 1, y, z) };
        let n2 = if axis_z { get_block_dim(w, dim, x, y, z + 1) } else { get_block_dim(w, dim, x + 1, y, z) };
        return sup_is_portal_frame_or_portal(below)
            && sup_is_portal_frame_or_portal(above)
            && sup_is_portal_frame_or_portal(n1)
            && sup_is_portal_frame_or_portal(n2);
    }

    // 17. Frogspawn -> water source below and air above
    if name == "minecraft:frogspawn" {
        return y > chunk::MIN_Y && below == blocks::WATER && (y >= chunk::MAX_Y || blocks::is_air_like(above));
    }

    // 18. Multiface blocks (glow_lichen, sculk_vein) -> at least one active face backed by a full sturdy block
    if name == "minecraft:glow_lichen" || name == "minecraft:sculk_vein" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        if sup_str_has_sub(st, "down=true") && y > chunk::MIN_Y && is_sturdy_top_support(below) { return true; }
        if sup_str_has_sub(st, "up=true") && y < chunk::MAX_Y && is_sturdy_bottom_support(above) { return true; }
        if sup_str_has_sub(st, "north=true") && is_full_side_support(get_block_dim(w, dim, x, y, z - 1)) { return true; }
        if sup_str_has_sub(st, "south=true") && is_full_side_support(get_block_dim(w, dim, x, y, z + 1)) { return true; }
        if sup_str_has_sub(st, "west=true") && is_full_side_support(get_block_dim(w, dim, x - 1, y, z)) { return true; }
        if sup_str_has_sub(st, "east=true") && is_full_side_support(get_block_dim(w, dim, x + 1, y, z)) { return true; }
        return false;
    }

    // 19. Amethyst buds & clusters -> 6-way facing attachment face must be sturdy
    if sup_is_amethyst_bud_name(name) {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let facing, ok_f = neighbor_dir_from_state(st);
        if !ok_f { return false; }
        if facing == NEIGHBOR_DIR_UP { return y > chunk::MIN_Y && is_sturdy_top_support(below); }
        if facing == NEIGHBOR_DIR_DOWN { return y < chunk::MAX_Y && is_sturdy_bottom_support(above); }
        let att = neighbor_dir_opposite(facing);
        let order = neighbor_update_order();
        for d in 6 {
            if order[d].dir == att {
                let sup = get_block_dim(w, dim, x + order[d].dx, y + order[d].dy, z + order[d].dz);
                return is_full_side_support(sup);
            }
        }
        return false;
    }

    // Fallback to shared placement validation for remaining support-dependent blocks
    // (lanterns, pressure plates, doors, vines, mushrooms, lily pads, nether wart, bamboo).
    return can_place_block_support_dim(w, dim, x, y, z, state, -1);
}

fn sup_is_portal_frame_or_portal(id: u16) -> bool {
    if id == blocks::OBSIDIAN { return true; }
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:nether_portal";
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
    var name: u8[>..] = [];
    blocks::append_name(state, name);

    // Wall-mounted single-face blocks (attachment is opposite of facing)
    if sup_is_wall_torch_name(name)
        || sup_str_ends_with(name, "_wall_banner")
        || sup_str_ends_with(name, "_wall_sign")
        || name == "minecraft:ladder"
        || sup_is_amethyst_bud_name(name) {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let facing, ok_f = neighbor_dir_from_state(st);
        if !ok_f { return true; }
        return changed_dir == neighbor_dir_opposite(facing);
    }

    // Wall hanging signs attach to either perpendicular horizontal axis
    if sup_str_ends_with(name, "_wall_hanging_sign") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let facing, ok_f = neighbor_dir_from_state(st);
        if !ok_f { return true; }
        if facing == NEIGHBOR_DIR_NORTH || facing == NEIGHBOR_DIR_SOUTH {
            return changed_dir == NEIGHBOR_DIR_WEST || changed_dir == NEIGHBOR_DIR_EAST;
        }
        return changed_dir == NEIGHBOR_DIR_NORTH || changed_dir == NEIGHBOR_DIR_SOUTH;
    }

    // Ceiling hanging signs
    if sup_str_ends_with(name, "_hanging_sign") {
        return changed_dir == NEIGHBOR_DIR_UP;
    }

    // Lanterns (hanging=true -> UP, hanging=false -> DOWN)
    if name == "minecraft:lantern" || name == "minecraft:soul_lantern" || sup_str_ends_with(name, "_lantern") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        return if sup_str_has_sub(st, "hanging=true") { changed_dir == NEIGHBOR_DIR_UP } else { changed_dir == NEIGHBOR_DIR_DOWN };
    }

    // Buttons & levers (face=floor / ceiling / wall)
    if name == "minecraft:lever" || sup_str_ends_with(name, "_button") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        if sup_str_has_sub(st, "face=floor") { return changed_dir == NEIGHBOR_DIR_DOWN; }
        if sup_str_has_sub(st, "face=ceiling") { return changed_dir == NEIGHBOR_DIR_UP; }
        let facing, ok_f = neighbor_dir_from_state(st);
        if !ok_f { return true; }
        return changed_dir == neighbor_dir_opposite(facing);
    }

    // Rails (DOWN + ascending slope side)
    if sup_is_rail_name(name) {
        if changed_dir == NEIGHBOR_DIR_DOWN { return true; }
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        if sup_str_has_sub(st, "shape=ascending_east") { return changed_dir == NEIGHBOR_DIR_EAST; }
        if sup_str_has_sub(st, "shape=ascending_west") { return changed_dir == NEIGHBOR_DIR_WEST; }
        if sup_str_has_sub(st, "shape=ascending_north") { return changed_dir == NEIGHBOR_DIR_NORTH; }
        if sup_str_has_sub(st, "shape=ascending_south") { return changed_dir == NEIGHBOR_DIR_SOUTH; }
        return false;
    }

    // Floor-attached blocks (only DOWN neighbor changes trigger survival pop)
    if sup_is_torch_name(name)
        || sup_str_ends_with(name, "_banner")
        || sup_str_ends_with(name, "_sign")
        || sup_str_ends_with(name, "_pressure_plate")
        || sup_str_ends_with(name, "_carpet")
        || name == "minecraft:redstone_wire"
        || name == "minecraft:repeater"
        || name == "minecraft:comparator"
        || name == "minecraft:snow"
        || name == "minecraft:frogspawn"
        || is_crop_block_name(name)
        || is_sapling_or_azalea_name(name) {
        return changed_dir == NEIGHBOR_DIR_DOWN;
    }

    // Cactus depends on DOWN and horizontal neighbors (not UP)
    if name == "minecraft:cactus" {
        return changed_dir != NEIGHBOR_DIR_UP;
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
        let nx = x + off.dx;
        let ny = y + off.dy;
        let nz = z + off.dz;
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
    var queue: NeighborPos[>..] = [];
    queue.push(NeighborPos { dim: dim, x: x, y: y, z: z, dir: 0 });
    var head:   i64 = 0;
    var broken: i32 = 0;
    let order = neighbor_update_order();

    while head < queue.len && broken < limit {
        let src = queue[head];
        head++;
        for i in 6 {
            if broken >= limit { break; }
            let off = order[i];
            let nx = src.x + off.dx;
            let ny = src.y + off.dy;
            let nz = src.z + off.dz;
            let nb, ok = get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if !ok || blocks::is_air_like(nb) { continue; }
            let changed_from_nb = neighbor_dir_opposite(off.dir);
            if !sup_depends_on_changed_dir(nb, changed_from_nb) { continue; }
            if !can_survive_dim(w, dim, nx, ny, nz, nb) {
                let _ = set_block_dim_raw(w, dim, nx, ny, nz, blocks::AIR);
                let _ = trigger_adjacent_observers_dim(w, dim, nx, ny, nz);
                broken++;
                queue.push(NeighborPos { dim: dim, x: nx, y: ny, z: nz, dir: off.dir });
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
    var checks: PendingSupportCheck[>..] = [];
    for c in g_pending_support_checks { checks.push(c); }
    g_pending_support_checks.clear();
    var total: i32 = 0;
    for c in checks {
        if c.cactus_only {
            let order = neighbor_update_order();
            for i in 6 {
                let off = order[i];
                let nx = c.x + off.dx;
                let ny = c.y + off.dy;
                let nz = c.z + off.dz;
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
