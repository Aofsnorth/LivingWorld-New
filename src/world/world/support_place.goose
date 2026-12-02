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

// Validates vanilla block placement support rules (soil, farmland, water, sand, light, supporting faces).
// `face` is the clicked face (0=DOWN, 1=UP, 2=NORTH, 3=SOUTH, 4=WEST, 5=EAST, or -1 if unspecified).
fn can_place_block_support_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16, face: i32) -> bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return false; }
    if blocks::is_air_like(state) { return true; }

    var name: u8[>..] = [];
    blocks::append_name(state, name);
    let below = if y > chunk::MIN_Y { get_block_dim(w, dim, x, y - 1, z) } else { blocks::AIR };
    let above = if y < chunk::MAX_Y { get_block_dim(w, dim, x, y + 1, z) } else { blocks::AIR };

    // 1. Saplings, mangrove propagules, and azaleas -> valid soil only
    if is_sapling_or_azalea_name(name) {
        return y > chunk::MIN_Y && is_valid_soil_block(below);
    }

    // 2. Bamboo -> valid soil, sand, red_sand, gravel, or bamboo
    if name == "minecraft:bamboo" || name == "minecraft:bamboo_sapling" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::SAND || below == blocks::RED_SAND || below == blocks::GRAVEL {
            return true;
        }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:bamboo" || bname == "minecraft:bamboo_sapling";
    }

    // 3. Crops -> farmland only
    if is_crop_block_name(name) {
        return y > chunk::MIN_Y && is_farmland_block(below);
    }

    // 4. Nether wart -> soul_sand only
    if name == "minecraft:nether_wart" {
        return y > chunk::MIN_Y && below == blocks::SOUL_SAND;
    }

    // 5. Sugar cane -> sugar_cane OR (soil/sand/mud adjacent to water)
    if name == "minecraft:sugar_cane" {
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
            var nname: u8[>..] = [];
            blocks::append_name(nb, nname);
            if nname == "minecraft:frosted_ice" { return true; }
        }
        return false;
    }

    // 6. Cactus -> sand/red_sand/cactus only, and no solid/lava/cactus horizontal neighbor
    if name == "minecraft:cactus" {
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

    // 7. Lily pad -> on top of water or ice, into air
    if name == "minecraft:lily_pad" {
        if y <= chunk::MIN_Y { return false; }
        let existing = get_block_dim(w, dim, x, y, z);
        if !blocks::is_air_like(existing) { return false; }
        if (blocks::is_water(below) && !blocks::is_waterlogged(below)) || below == blocks::ICE {
            return true;
        }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:frosted_ice";
    }

    // 8. Mushrooms -> full solid block + (mycelium/podzol/nylium OR light < 13)
    if name == "minecraft:brown_mushroom" || name == "minecraft:red_mushroom" {
        if y <= chunk::MIN_Y || !is_full_solid_block(below) { return false; }
        if below == blocks::MYCELIUM { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        if bname == "minecraft:podzol"
            || bname == "minecraft:crimson_nylium"
            || bname == "minecraft:warped_nylium" {
            return true;
        }
        let sky = get_sky_light_if_loaded_dim(w, dim, x, y, z);
        let blk = get_block_light_if_loaded_dim(w, dim, x, y, z);
        let raw_light = if sky > blk { sky } else { blk };
        return raw_light < 13;
    }

    // 9. Dead bush / dry grass / wither rose / nether roots & fungi / general flowers & foliage
    if name == "minecraft:dead_bush" || name == "minecraft:short_dry_grass" || name == "minecraft:tall_dry_grass" {
        if y <= chunk::MIN_Y { return false; }
        if below == blocks::SAND || below == blocks::RED_SAND || is_valid_soil_block(below) { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return is_terracotta_name(bname);
    }
    if name == "minecraft:wither_rose" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::NETHERRACK || below == blocks::SOUL_SAND { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:soul_soil";
    }
    if name == "minecraft:crimson_fungus"
        || name == "minecraft:warped_fungus"
        || name == "minecraft:crimson_roots"
        || name == "minecraft:warped_roots"
        || name == "minecraft:nether_sprouts" {
        if y <= chunk::MIN_Y { return false; }
        if is_valid_soil_block(below) || below == blocks::MYCELIUM { return true; }
        var bname: u8[>..] = [];
        blocks::append_name(below, bname);
        return bname == "minecraft:crimson_nylium"
            || bname == "minecraft:warped_nylium"
            || bname == "minecraft:soul_soil";
    }
    if is_plant_ground_name(name) {
        if y <= chunk::MIN_Y || !is_valid_soil_block(below) { return false; }
        if blocks::is_double_plant(state) {
            return y < chunk::MAX_Y && blocks::is_replaceable(above);
        }
        return true;
    }

    // 10. Wall torches -> sturdy full side face behind facing
    if name == "minecraft:wall_torch"
        || name == "minecraft:soul_wall_torch"
        || name == "minecraft:redstone_wall_torch"
        || name == "minecraft:copper_wall_torch" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 11. Floor torches -> center top support below
    if name == "minecraft:torch"
        || name == "minecraft:soul_torch"
        || name == "minecraft:redstone_torch"
        || name == "minecraft:copper_torch" {
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 12. Lanterns -> center bottom support when hanging, center top support when standing
    if (name == "minecraft:lantern" || name == "minecraft:soul_lantern" || sup_str_ends_with(name, "_lantern"))
        && name != "minecraft:sea_lantern"
        && name != "minecraft:jack_o_lantern" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        if sup_str_has_sub(st, "hanging=true") {
            return y < chunk::MAX_Y && is_center_bottom_support(above);
        }
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 13. Redstone wire, repeaters, comparators, rails -> sturdy full top face below
    if name == "minecraft:redstone_wire"
        || name == "minecraft:repeater"
        || name == "minecraft:comparator"
        || name == "minecraft:rail"
        || name == "minecraft:powered_rail"
        || name == "minecraft:detector_rail"
        || name == "minecraft:activator_rail" {
        return y > chunk::MIN_Y && is_sturdy_top_support(below);
    }

    // 14. Carpets -> non-air, non-fluid block below
    if sup_str_ends_with(name, "_carpet") {
        return y > chunk::MIN_Y && !blocks::is_air_like(below) && !blocks::is_fluid(below);
    }

    // 15. Pressure plates -> center top support below
    if sup_str_ends_with(name, "_pressure_plate") {
        return y > chunk::MIN_Y && is_center_top_support(below);
    }

    // 16. Doors -> sturdy top support below + replaceable cell above
    if sup_str_ends_with(name, "_door") && !sup_str_ends_with(name, "_trapdoor") {
        return y > chunk::MIN_Y && y < chunk::MAX_Y
            && is_sturdy_top_support(below)
            && blocks::is_replaceable(above);
    }

    // 17. Beds -> replaceable head cell in facing direction
    if sup_str_ends_with(name, "_bed") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let head_blk = get_block_dim(w, dim, x + fdx, y, z + fdz);
        return blocks::is_replaceable(head_blk);
    }

    // 18. Levers and buttons -> sturdy supporting face matching floor/ceiling/wall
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

    // 19. Ladders -> wall-only, full sturdy side face behind facing
    if name == "minecraft:ladder" {
        if face == 0 || face == 1 { return false; }
        var st: u8[>..] = [];
        blocks::append_canonical_state(state, st);
        let fdx, fdz, ok_f = state_facing_xz(st);
        if !ok_f { return false; }
        let sup = get_block_dim(w, dim, x - fdx, y, z - fdz);
        return is_full_side_support(sup);
    }

    // 20. Signs and banners -> valid supporting block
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

    // 21. Vines -> adjacent full side support, or full solid / vine above
    if name == "minecraft:vine" {
        if y < chunk::MAX_Y {
            if is_full_side_support(above) { return true; }
            var aname: u8[>..] = [];
            blocks::append_name(above, aname);
            if aname == "minecraft:vine" { return true; }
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

    return true;
}

fn can_place_block_support(w: World&, x: i32, y: i32, z: i32, state: u16, face: i32) -> bool {
    return can_place_block_support_dim(w, DIM_OVERWORLD, x, y, z, state, face);
}

// Collects all loaded neighbors of (x, y, z) in exact vanilla Java 26.3 order:
// WEST, EAST, DOWN, UP, NORTH, SOUTH. Pass skip_dir = -1 to include all 6.
