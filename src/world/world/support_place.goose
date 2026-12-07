// Vanilla Java 26.3 neighbor-update order, observer 2-tick pulse trigger helper,
// and block support/survival rules (`can_survive`).
// Zero hardcoded raw block IDs: all block identification uses `blocks::*`.
//
// Public invariants:
// - `can_place_block_support_dim` rejects out-of-bounds Y (`< MIN_Y || > MAX_Y`), always allows air-like states,
//   and validates soil/farmland/water/supporting-face rules without hardcoded raw block state IDs.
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

// Module-level scratch buffers for transient block name and canonical state lookups.
var _supp_place_name_buf:     u8[>..] = [];
var _supp_place_adj_name_buf: u8[>..] = [];
var _supp_place_state_buf:    u8[>..] = [];

fn is_full_side_support(id: u16) -> bool {
    return is_full_solid_block(id);
}

fn state_facing_xz(st: const u8[:]) -> i32, i32, bool {
    if sup_str_has_sub(st, "facing=north") { return 0, -1, true; }
    if sup_str_has_sub(st, "facing=south") { return 0, 1, true; }
    if sup_str_has_sub(st, "facing=west") { return -1, 0, true; }
    if sup_str_has_sub(st, "facing=east") { return 1, 0, true; }
    return 0, 0, false;
}

// Validates vanilla block placement or survival support rules (soil, farmland, water, sand, light, faces).
// `face` is the clicked face (0=DOWN, 1=UP, 2=NORTH, 3=SOUTH, 4=WEST, 5=EAST, or -1 if unspecified).
// When `for_placement` is false (survival checks for already-placed blocks), placement-only occupancy
// checks (`is_air_like(existing)` for `lily_pad`, `is_replaceable(other_half)` for double plants/doors/beds)
// are skipped in favor of paired-half survival rules.
fn can_support_block_dim(
    w:             World&,
    dim:           i32,
    x:             i32,
    y:             i32,
    z:             i32,
    state:         u16,
    face:          i32,
    for_placement: bool,
) -> bool {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y || y > max_y { return false; }
    if blocks::is_air_like(state) { return true; }

    _supp_place_name_buf.clear();
    blocks::append_name(state, _supp_place_name_buf);
    let below = if y > min_y { get_block_dim(w, dim, x, y - 1, z) } else { blocks::AIR };
    let above = if y < max_y { get_block_dim(w, dim, x, y + 1, z) } else { blocks::AIR };

    // 1. Saplings, mangrove propagules, and azaleas -> valid soil only
    if is_sapling_or_azalea_name(_supp_place_name_buf) {
        return y > min_y && is_valid_soil_block(below);
    }

    // 2. Bamboo -> valid soil, sand, red_sand, gravel, or bamboo
    if _supp_place_name_buf == "minecraft:bamboo" || _supp_place_name_buf == "minecraft:bamboo_sapling" {
        if y <= min_y { return false; }
        if is_valid_soil_block(below) || below == blocks::SAND || below == blocks::RED_SAND || below == blocks::GRAVEL {
            return true;
        }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(below, _supp_place_adj_name_buf);
        return _supp_place_adj_name_buf == "minecraft:bamboo"
            || _supp_place_adj_name_buf == "minecraft:bamboo_sapling";
    }

    // 3. Crops -> farmland only
    if is_crop_block_name(_supp_place_name_buf) {
        return y > chunk::MIN_Y && is_farmland_block(below);
    }

    // 4. Nether wart -> soul_sand only
    if _supp_place_name_buf == "minecraft:nether_wart" {
        return y > chunk::MIN_Y && below == blocks::SOUL_SAND;
    }

    // 5. Sugar cane -> sugar_cane OR (soil/sand/mud adjacent to water)
    if _supp_place_name_buf == "minecraft:sugar_cane" {
        if y <= chunk::MIN_Y { return false; }
        if is_sugar_cane_block(below) { return true; }
        let soil_ok = (is_valid_soil_block(below) && !is_farmland_block(below))
            || below == blocks::SAND
            || below == blocks::RED_SAND;
        if !soil_ok { return false; }
        let dx4: i32[4] = [1, -1, 0, 0];
        let dz4: i32[4] = [0, 0, 1, -1];
        for d in 4 {
            let nb = get_block_dim(w, dim, x + dx4[d], y - 1, z + dz4[d]);
            if is_water_state(nb) { return true; }
            _supp_place_adj_name_buf.clear();
            blocks::append_name(nb, _supp_place_adj_name_buf);
            if _supp_place_adj_name_buf == "minecraft:frosted_ice" { return true; }
        }
        return false;
    }

    // 6. Cactus -> sand/red_sand/cactus only, and no solid/lava/cactus horizontal neighbor
    if _supp_place_name_buf == "minecraft:cactus" {
        if y <= chunk::MIN_Y { return false; }
        if below != blocks::SAND && below != blocks::RED_SAND && !is_cactus_block(below) {
            return false;
        }
        let dx4: i32[4] = [1, -1, 0, 0];
        let dz4: i32[4] = [0, 0, 1, -1];
        for d in 4 {
            let nb = get_block_dim(w, dim, x + dx4[d], y, z + dz4[d]);
            if blocks::is_solid(nb) || is_lava_state(nb) || is_cactus_block(nb) {
                return false;
            }
        }
        return true;
    }

    // 7. Lily pad -> on top of water or ice (placement also requires target cell to be air-like)
    if _supp_place_name_buf == "minecraft:lily_pad" {
        if y <= chunk::MIN_Y { return false; }
        if for_placement {
            let existing = get_block_dim(w, dim, x, y, z);
            if !blocks::is_air_like(existing) { return false; }
        }
        if (blocks::is_water(below) && !blocks::is_waterlogged(below)) || below == blocks::ICE {
            return true;
        }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(below, _supp_place_adj_name_buf);
        return _supp_place_adj_name_buf == "minecraft:frosted_ice";
    }

    // 8. Mushrooms -> full solid block + (mycelium/podzol/nylium OR light < 13)
    if _supp_place_name_buf == "minecraft:brown_mushroom" || _supp_place_name_buf == "minecraft:red_mushroom" {
        if y <= chunk::MIN_Y || !is_full_solid_block(below) { return false; }
        if below == blocks::MYCELIUM { return true; }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(below, _supp_place_adj_name_buf);
        if _supp_place_adj_name_buf == "minecraft:podzol"
            || _supp_place_adj_name_buf == "minecraft:crimson_nylium"
            || _supp_place_adj_name_buf == "minecraft:warped_nylium" {
            return true;
        }
        let sky = get_sky_light_if_loaded_dim(w, dim, x, y, z);
        let blk = get_block_light_if_loaded_dim(w, dim, x, y, z);
        let raw_light = if sky > blk { sky } else { blk };
        return raw_light < 13;
    }

    // 9. Dead bush / dry grass / wither rose / nether roots & fungi / general flowers & foliage
    if _supp_place_name_buf == "minecraft:dead_bush"
        || _supp_place_name_buf == "minecraft:short_dry_grass"
        || _supp_place_name_buf == "minecraft:tall_dry_grass" {
        if y <= chunk::MIN_Y { return false; }
        if below == blocks::SAND || below == blocks::RED_SAND || is_valid_soil_block(below) { return true; }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(below, _supp_place_adj_name_buf);
        return is_terracotta_name(_supp_place_adj_name_buf);
    }
    if _supp_place_name_buf == "minecraft:wither_rose" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::NETHERRACK || below == blocks::SOUL_SAND { return true; }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(below, _supp_place_adj_name_buf);
        return _supp_place_adj_name_buf == "minecraft:soul_soil";
    }
    if _supp_place_name_buf == "minecraft:crimson_fungus"
        || _supp_place_name_buf == "minecraft:warped_fungus"
        || _supp_place_name_buf == "minecraft:crimson_roots"
        || _supp_place_name_buf == "minecraft:warped_roots"
        || _supp_place_name_buf == "minecraft:nether_sprouts" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::MYCELIUM { return true; }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(below, _supp_place_adj_name_buf);
        return _supp_place_adj_name_buf == "minecraft:crimson_nylium"
            || _supp_place_adj_name_buf == "minecraft:warped_nylium"
            || _supp_place_adj_name_buf == "minecraft:soul_soil";
    }
    if is_plant_ground_name(_supp_place_name_buf) {
        if y <= chunk::MIN_Y { return false; }
        if blocks::is_double_plant(state) {
            if for_placement {
                return is_valid_soil_block(below) && y < chunk::MAX_Y && blocks::is_replaceable(above);
            }
            _supp_place_state_buf.clear();
            blocks::append_canonical_state(state, _supp_place_state_buf);
            if sup_str_has_sub(_supp_place_state_buf, "half=upper") {
                _supp_place_adj_name_buf.clear();
                blocks::append_name(below, _supp_place_adj_name_buf);
                if _supp_place_adj_name_buf != _supp_place_name_buf { return false; }
                _supp_place_state_buf.clear();
                blocks::append_canonical_state(below, _supp_place_state_buf);
                return sup_str_has_sub(_supp_place_state_buf, "half=lower");
            }
        }
        return is_valid_soil_block(below);
    }

    // 10. Wall torches -> sturdy full side face behind facing
    if _supp_place_name_buf == "minecraft:wall_torch"
        || _supp_place_name_buf == "minecraft:soul_wall_torch"
        || _supp_place_name_buf == "minecraft:redstone_wall_torch"
        || _supp_place_name_buf == "minecraft:copper_wall_torch" {
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(state, _supp_place_state_buf);
        let fdx, fdz, ok_f = state_facing_xz(_supp_place_state_buf);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 11. Floor torches -> center top support below
    if _supp_place_name_buf == "minecraft:torch"
        || _supp_place_name_buf == "minecraft:soul_torch"
        || _supp_place_name_buf == "minecraft:redstone_torch"
        || _supp_place_name_buf == "minecraft:copper_torch" {
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 12. Lanterns -> center bottom support when hanging, center top support when standing
    if (_supp_place_name_buf == "minecraft:lantern"
        || _supp_place_name_buf == "minecraft:soul_lantern"
        || sup_str_ends_with(_supp_place_name_buf, "_lantern"))
        && _supp_place_name_buf != "minecraft:sea_lantern"
        && _supp_place_name_buf != "minecraft:jack_o_lantern" {
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(state, _supp_place_state_buf);
        if sup_str_has_sub(_supp_place_state_buf, "hanging=true") {
            return y < chunk::MAX_Y && is_center_bottom_support(above);
        }
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 13. Redstone wire, repeaters, comparators, rails -> sturdy full top face below
    if _supp_place_name_buf == "minecraft:redstone_wire"
        || _supp_place_name_buf == "minecraft:repeater"
        || _supp_place_name_buf == "minecraft:comparator"
        || _supp_place_name_buf == "minecraft:rail"
        || _supp_place_name_buf == "minecraft:powered_rail"
        || _supp_place_name_buf == "minecraft:detector_rail"
        || _supp_place_name_buf == "minecraft:activator_rail" {
        return y > chunk::MIN_Y && is_sturdy_top_support(below);
    }

    // 14. Carpets -> non-air, non-fluid block below
    if sup_str_ends_with(_supp_place_name_buf, "_carpet") {
        return y > chunk::MIN_Y && !blocks::is_air_like(below) && !blocks::is_fluid(below);
    }

    // 15. Pressure plates -> center top support below
    if sup_str_ends_with(_supp_place_name_buf, "_pressure_plate") {
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 16. Doors -> placement requires sturdy top below + replaceable cell above;
    // survival requires paired opposite half without rejecting the already-placed partner.
    if sup_str_ends_with(_supp_place_name_buf, "_door") && !sup_str_ends_with(_supp_place_name_buf, "_trapdoor") {
        if for_placement {
            return y > chunk::MIN_Y && y < chunk::MAX_Y
                && is_sturdy_top_support(below)
                && blocks::is_replaceable(above);
        }
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(state, _supp_place_state_buf);
        if sup_str_has_sub(_supp_place_state_buf, "half=upper") {
            if y <= chunk::MIN_Y { return false; }
            _supp_place_adj_name_buf.clear();
            blocks::append_name(below, _supp_place_adj_name_buf);
            if _supp_place_adj_name_buf != _supp_place_name_buf { return false; }
            _supp_place_state_buf.clear();
            blocks::append_canonical_state(below, _supp_place_state_buf);
            return sup_str_has_sub(_supp_place_state_buf, "half=lower");
        }
        if y <= chunk::MIN_Y || y >= chunk::MAX_Y || !is_sturdy_top_support(below) { return false; }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(above, _supp_place_adj_name_buf);
        if _supp_place_adj_name_buf != _supp_place_name_buf { return false; }
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(above, _supp_place_state_buf);
        return sup_str_has_sub(_supp_place_state_buf, "half=upper");
    }

    // 17. Beds -> placement requires replaceable head cell in facing direction;
    // survival requires the paired opposite half (foot <-> head) of the same bed block.
    if sup_str_ends_with(_supp_place_name_buf, "_bed") {
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(state, _supp_place_state_buf);
        if for_placement {
            let fdx, fdz, ok_f = state_facing_xz(_supp_place_state_buf);
            if !ok_f { return false; }
            let head_blk = get_block_dim(w, dim, x + fdx, y, z + fdz);
            return blocks::is_replaceable(head_blk);
        }
        let is_foot = sup_str_has_sub(_supp_place_state_buf, "part=foot");
        let is_head = !is_foot && sup_str_has_sub(_supp_place_state_buf, "part=head");
        if !is_foot && !is_head { return true; }
        let fdx, fdz, ok_f = state_facing_xz(_supp_place_state_buf);
        if !ok_f { return true; }
        let px = if is_foot { x + fdx } else { x - fdx };
        let pz = if is_foot { z + fdz } else { z - fdz };
        let partner, pok = get_block_if_loaded_dim(w, dim, px, y, pz);
        if !pok { return true; }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(partner, _supp_place_adj_name_buf);
        if _supp_place_adj_name_buf != _supp_place_name_buf { return false; }
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(partner, _supp_place_state_buf);
        return if is_foot {
            sup_str_has_sub(_supp_place_state_buf, "part=head")
        } else {
            sup_str_has_sub(_supp_place_state_buf, "part=foot")
        };
    }

    // 18. Levers and buttons -> sturdy supporting face matching floor/ceiling/wall
    if _supp_place_name_buf == "minecraft:lever" || sup_str_ends_with(_supp_place_name_buf, "_button") {
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(state, _supp_place_state_buf);
        if sup_str_has_sub(_supp_place_state_buf, "face=floor") {
            return y > chunk::MIN_Y && is_sturdy_top_support(below);
        }
        if sup_str_has_sub(_supp_place_state_buf, "face=ceiling") {
            return y < chunk::MAX_Y && is_sturdy_bottom_support(above);
        }
        let fdx, fdz, ok_f = state_facing_xz(_supp_place_state_buf);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 19. Ladders -> wall-only, full sturdy side face behind facing
    if _supp_place_name_buf == "minecraft:ladder" {
        if face == 0 || face == 1 { return false; }
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(state, _supp_place_state_buf);
        let fdx, fdz, ok_f = state_facing_xz(_supp_place_state_buf);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 20. Signs and banners -> valid supporting block
    if sup_str_ends_with(_supp_place_name_buf, "_wall_hanging_sign") {
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(state, _supp_place_state_buf);
        let fdx, fdz, ok_f = state_facing_xz(_supp_place_state_buf);
        if !ok_f { return false; }
        let s1 = get_block_dim(w, dim, x + fdz, y, z + fdx);
        let s2 = get_block_dim(w, dim, x - fdz, y, z - fdx);
        return blocks::is_solid(s1) || blocks::is_solid(s2);
    }
    if sup_str_ends_with(_supp_place_name_buf, "_hanging_sign") {
        return y < chunk::MAX_Y && is_center_bottom_support(above);
    }
    if sup_str_ends_with(_supp_place_name_buf, "_wall_sign") || sup_str_ends_with(_supp_place_name_buf, "_wall_banner") {
        _supp_place_state_buf.clear();
        blocks::append_canonical_state(state, _supp_place_state_buf);
        let fdx, fdz, ok_f = state_facing_xz(_supp_place_state_buf);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return blocks::is_solid(sup);
    }
    if sup_str_ends_with(_supp_place_name_buf, "_sign") || sup_str_ends_with(_supp_place_name_buf, "_banner") {
        return y > chunk::MIN_Y && blocks::is_solid(below);
    }

    // 21. Vines -> adjacent full side support, or full solid / vine above
    if _supp_place_name_buf == "minecraft:vine" {
        if y < chunk::MAX_Y {
            if is_full_side_support(above) { return true; }
            _supp_place_adj_name_buf.clear();
            blocks::append_name(above, _supp_place_adj_name_buf);
            if _supp_place_adj_name_buf == "minecraft:vine" { return true; }
        }
        let dx4: i32[4] = [1, -1, 0, 0];
        let dz4: i32[4] = [0, 0, 1, -1];
        for d in 4 {
            let nb = get_block_dim(w, dim, x + dx4[d], y, z + dz4[d]);
            if is_full_side_support(nb) { return true; }
        }
        return false;
    }

    // 22. Snow layers -> sturdy top support below (not ice, packed_ice, or barrier)
    if _supp_place_name_buf == "minecraft:snow" {
        if y <= chunk::MIN_Y { return false; }
        if below == blocks::ICE { return false; }
        _supp_place_adj_name_buf.clear();
        blocks::append_name(below, _supp_place_adj_name_buf);
        if _supp_place_adj_name_buf == "minecraft:packed_ice" || _supp_place_adj_name_buf == "minecraft:barrier" {
            return false;
        }
        if _supp_place_adj_name_buf == "minecraft:honey_block"
            || _supp_place_adj_name_buf == "minecraft:mud"
            || below == blocks::SOUL_SAND {
            return true;
        }
        return is_sturdy_top_support(below);
    }

    return true;
}

fn can_place_block_support_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16, face: i32) -> bool {
    return can_support_block_dim(w, dim, x, y, z, state, face, true);
}

fn can_place_block_support(w: World&, x: i32, y: i32, z: i32, state: u16, face: i32) -> bool {
    return can_place_block_support_dim(w, DIM_OVERWORLD, x, y, z, state, face);
}

// Collects all loaded neighbors of (x, y, z) in exact vanilla Java 26.3 order:
// WEST, EAST, DOWN, UP, NORTH, SOUTH. Pass skip_dir = -1 to include all 6.
