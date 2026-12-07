// Bedrock Edition vanilla block placement validation and face-support rules.
namespace bedrock_proto;

import gameplay.blocks;
import world.world;
import protocol.bedrock.play_inventory;

const BLK_I32_MIN: i32 = -2147483647 - 1;
const BLK_I32_MAX: i32 = 2147483647;

fn bedrock_dim_min_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER || dim == world::DIM_END { return 0; }
    return -64;
}

fn bedrock_dim_max_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER { return 127; }
    if dim == world::DIM_END { return 255; }
    return 319;
}

fn bedrock_y_in_bounds(dim: i32, y: i32) -> bool {
    return y >= bedrock_dim_min_y(dim) && y <= bedrock_dim_max_y(dim);
}

fn is_door_name(name: const u8[:]) -> bool {
    return name_ends_with(name, "_door") && !name_ends_with(name, "_trapdoor");
}

fn resolve_door_upper_state(lower_id: u16) -> u16 {
    var st: u8[>..] = [];
    blocks::append_canonical_state(lower_id, st);
    let needle: const u8[:] = "half=lower";
    let repl:   const u8[:] = "half=upper";
    if st.len < needle.len { return blocks::AIR; }
    var pos: i64 = -1;
    let limit = st.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            if st[i + j] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched {
            pos = i;
            break;
        }
    }
    if pos < 0 { return blocks::AIR; }
    var upper_st: u8[>..] = [];
    for i in pos { upper_st.push(st[i]); }
    for b in repl { upper_st.push(b); }
    var k = pos + needle.len;
    while k < st.len {
        upper_st.push(st[k]);
        k++;
    }
    let uid = blocks::id_by_state_str(upper_st);
    if uid <= 0 || uid > 65535 { return blocks::AIR; }
    return uid as u16;
}

fn try_offset_block_by_face(bx: i32, by: i32, bz: i32, face: i32) -> i32, i32, i32, bool {
    if face == 0 {
        if by == BLK_I32_MIN { return bx, by, bz, false; }
        return bx, by - 1, bz, true;
    }
    if face == 1 {
        if by == BLK_I32_MAX { return bx, by, bz, false; }
        return bx, by + 1, bz, true;
    }
    if face == 2 {
        if bz == BLK_I32_MIN { return bx, by, bz, false; }
        return bx, by, bz - 1, true;
    }
    if face == 3 {
        if bz == BLK_I32_MAX { return bx, by, bz, false; }
        return bx, by, bz + 1, true;
    }
    if face == 4 {
        if bx == BLK_I32_MIN { return bx, by, bz, false; }
        return bx - 1, by, bz, true;
    }
    if face == 5 {
        if bx == BLK_I32_MAX { return bx, by, bz, false; }
        return bx + 1, by, bz, true;
    }
    return bx, by, bz, false;
}

fn offset_block_by_face(bx: i32, by: i32, bz: i32, face: i32) -> i32, i32, i32 {
    let ox, oy, oz, _ = try_offset_block_by_face(bx, by, bz, face);
    return ox, oy, oz;
}

fn is_valid_soil_name(name: const u8[:]) -> bool {
    return name == "minecraft:dirt"
        || name == "minecraft:grass_block"
        || name == "minecraft:podzol"
        || name == "minecraft:coarse_dirt"
        || name == "minecraft:mycelium"
        || name == "minecraft:rooted_dirt"
        || name == "minecraft:moss_block"
        || name == "minecraft:pale_moss_block"
        || name == "minecraft:mud"
        || name == "minecraft:muddy_mangrove_roots"
        || name == "minecraft:farmland";
}

fn brbr_is_dry_grass_ground_name(name: const u8[:]) -> bool {
    return is_valid_soil_name(name)
        || name == "minecraft:sand"
        || name == "minecraft:red_sand"
        || name == "minecraft:suspicious_sand"
        || name == "minecraft:terracotta"
        || name_ends_with(name, "_terracotta");
}

fn is_sapling_name(name: const u8[:]) -> bool {
    return name_ends_with(name, "_sapling")
        || name == "minecraft:mangrove_propagule"
        || name == "minecraft:azalea"
        || name == "minecraft:flowering_azalea";
}

fn is_flower_or_grass_name(name: const u8[:]) -> bool {
    return name == "minecraft:short_grass"
        || name == "minecraft:tall_grass"
        || name == "minecraft:fern"
        || name == "minecraft:large_fern"
        || name == "minecraft:red_shrub"
        || name == "minecraft:bush"
        || name == "minecraft:firefly_bush"
        || name == "minecraft:short_dry_grass"
        || name == "minecraft:tall_dry_grass"
        || name == "minecraft:wildflowers"
        || name == "minecraft:pink_petals"
        || name == "minecraft:sweet_berry_bush"
        || name == "minecraft:dandelion"
        || name == "minecraft:poppy"
        || name == "minecraft:blue_orchid"
        || name == "minecraft:allium"
        || name == "minecraft:azure_bluet"
        || name == "minecraft:red_tulip"
        || name == "minecraft:orange_tulip"
        || name == "minecraft:white_tulip"
        || name == "minecraft:pink_tulip"
        || name == "minecraft:oxeye_daisy"
        || name == "minecraft:cornflower"
        || name == "minecraft:lily_of_the_valley"
        || name == "minecraft:torchflower"
        || name == "minecraft:closed_eyeblossom"
        || name == "minecraft:open_eyeblossom"
        || name == "minecraft:wither_rose"
        || name == "minecraft:sunflower"
        || name == "minecraft:lilac"
        || name == "minecraft:rose_bush"
        || name == "minecraft:peony"
        || name == "minecraft:pitcher_plant";
}

fn is_crop_name(name: const u8[:]) -> bool {
    return name == "minecraft:wheat"
        || name == "minecraft:carrots"
        || name == "minecraft:potatoes"
        || name == "minecraft:beetroots"
        || name == "minecraft:melon_stem"
        || name == "minecraft:pumpkin_stem"
        || name == "minecraft:torchflower_crop"
        || name == "minecraft:pitcher_crop";
}

fn is_sugar_cane_ground_name(name: const u8[:]) -> bool {
    return name == "minecraft:sand"
        || name == "minecraft:red_sand"
        || name == "minecraft:suspicious_sand"
        || name == "minecraft:dirt"
        || name == "minecraft:grass_block"
        || name == "minecraft:podzol"
        || name == "minecraft:coarse_dirt"
        || name == "minecraft:mycelium"
        || name == "minecraft:rooted_dirt"
        || name == "minecraft:moss_block"
        || name == "minecraft:pale_moss_block"
        || name == "minecraft:mud"
        || name == "minecraft:muddy_mangrove_roots";
}

fn is_solid_top_support(blk: u16) -> bool {
    if blocks::is_air_like(blk) || blocks::is_fluid(blk) || blocks::is_replaceable(blk) {
        return false;
    }
    var name: u8[>..] = [];
    blocks::append_name(blk, name);
    if name_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(blk, st);
        return name_contains(st, "type=top") || name_contains(st, "type=double");
    }
    if name_ends_with(name, "_stairs") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(blk, st);
        return name_contains(st, "half=top");
    }
    if blocks::is_solid(blk) { return true; }
    if name == "minecraft:farmland"
        || name == "minecraft:dirt_path"
        || name == "minecraft:mud"
        || name == "minecraft:soul_sand"
        || name == "minecraft:hopper"
        || name == "minecraft:scaffolding" {
        return true;
    }
    return false;
}

fn brbr_is_solid_face_support_for_face(blk: u16, face: i32) -> bool {
    if blocks::is_air_like(blk) || blocks::is_fluid(blk) || blocks::is_replaceable(blk) {
        return false;
    }
    var name: u8[>..] = [];
    blocks::append_name(blk, name);
    if name_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(blk, st);
        if name_contains(st, "type=double") { return true; }
        if face == 0 { return name_contains(st, "type=bottom"); }
        if face == 1 { return name_contains(st, "type=top"); }
        return false;
    }
    if name_ends_with(name, "_stairs") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(blk, st);
        if face == 0 { return name_contains(st, "half=bottom"); }
        if face == 1 { return name_contains(st, "half=top"); }
    }
    return blocks::is_solid(blk);
}

fn is_solid_face_support(blk: u16) -> bool {
    return brbr_is_solid_face_support_for_face(blk, 2);
}

fn has_adjacent_water(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let dx: i32[4] = [1, -1, 0, 0];
    let dz: i32[4] = [0, 0, 1, -1];
    for i in 4 {
        if (dx[i] < 0 && x == BLK_I32_MIN) || (dx[i] > 0 && x == BLK_I32_MAX) { continue; }
        if (dz[i] < 0 && z == BLK_I32_MIN) || (dz[i] > 0 && z == BLK_I32_MAX) { continue; }
        let nb = world::get_block_dim(w, dim, x + dx[i], y, z + dz[i]);
        if blocks::is_water(nb) || blocks::is_waterlogged(nb) {
            return true;
        }
        var nb_name: u8[>..] = [];
        blocks::append_name(nb, nb_name);
        if nb_name == "minecraft:frosted_ice" {
            return true;
        }
    }
    return false;
}

fn has_cactus_blocking_neighbor(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let dx: i32[4] = [1, -1, 0, 0];
    let dz: i32[4] = [0, 0, 1, -1];
    for i in 4 {
        if (dx[i] < 0 && x == BLK_I32_MIN) || (dx[i] > 0 && x == BLK_I32_MAX) { continue; }
        if (dz[i] < 0 && z == BLK_I32_MIN) || (dz[i] > 0 && z == BLK_I32_MAX) { continue; }
        let nb = world::get_block_dim(w, dim, x + dx[i], y, z + dz[i]);
        if blocks::is_solid(nb) || blocks::is_lava(nb) {
            return true;
        }
        var nb_name: u8[>..] = [];
        blocks::append_name(nb, nb_name);
        if nb_name == "minecraft:cactus" {
            return true;
        }
    }
    return false;
}

fn support_block_for_face(w: world::World&, dim: i32, px: i32, py: i32, pz: i32, face: i32) -> u16, bool {
    let min_y = bedrock_dim_min_y(dim);
    let max_y = bedrock_dim_max_y(dim);
    if face == 0 {
        if py >= max_y || py < min_y - 1 { return blocks::AIR, false; }
        return world::get_block_dim(w, dim, px, py + 1, pz), true;
    }
    if face == 1 {
        if py <= min_y || py > max_y + 1 { return blocks::AIR, false; }
        return world::get_block_dim(w, dim, px, py - 1, pz), true;
    }
    if py < min_y || py > max_y { return blocks::AIR, false; }
    if face == 2 {
        if pz == BLK_I32_MAX { return blocks::AIR, false; }
        return world::get_block_dim(w, dim, px, py, pz + 1), true;
    }
    if face == 3 {
        if pz == BLK_I32_MIN { return blocks::AIR, false; }
        return world::get_block_dim(w, dim, px, py, pz - 1), true;
    }
    if face == 4 {
        if px == BLK_I32_MAX { return blocks::AIR, false; }
        return world::get_block_dim(w, dim, px + 1, py, pz), true;
    }
    if face == 5 {
        if px == BLK_I32_MIN { return blocks::AIR, false; }
        return world::get_block_dim(w, dim, px - 1, py, pz), true;
    }
    return blocks::AIR, false;
}

fn can_place_vanilla_block_dim(
    w:        world::World&,
    dim:      i32,
    px:       i32,
    py:       i32,
    pz:       i32,
    face:     i32,
    bname:    const u8[:],
    place_id: u16,
    existing: u16,
) -> bool {
    let min_y = bedrock_dim_min_y(dim);
    let max_y = bedrock_dim_max_y(dim);
    if py < min_y || py > max_y { return false; }

    let has_below = py > min_y;
    let below = if has_below { world::get_block_dim(w, dim, px, py - 1, pz) } else { blocks::AIR };
    var below_name: u8[>..] = [];
    if has_below { blocks::append_name(below, below_name); }

    // Saplings, azalea & mangrove propagule: on valid soil (azalea/propagule also allow clay)
    if is_sapling_name(bname) {
        if !has_below { return false; }
        if is_valid_soil_name(below_name) { return true; }
        return below_name == "minecraft:clay"
            && (bname == "minecraft:azalea"
                || bname == "minecraft:flowering_azalea"
                || bname == "minecraft:mangrove_propagule");
    }

    // Leaf litter: on any valid solid top support
    if bname == "minecraft:leaf_litter" {
        return has_below && is_solid_top_support(below);
    }

    // Flowers, tall grass, ferns, shrubs: ONLY on valid soil (wither_rose also allows nether soil; dry grass also allows sand/terracotta)
    if is_flower_or_grass_name(bname) {
        if !has_below { return false; }
        let soil_ok = is_valid_soil_name(below_name)
            || ((bname == "minecraft:short_dry_grass" || bname == "minecraft:tall_dry_grass")
                && brbr_is_dry_grass_ground_name(below_name))
            || (bname == "minecraft:wither_rose"
                && (below_name == "minecraft:netherrack"
                    || below_name == "minecraft:soul_sand"
                    || below_name == "minecraft:soul_soil"));
        if !soil_ok { return false; }
        if blocks::is_double_plant(place_id) {
            return py < max_y && blocks::is_replaceable(world::get_block_dim(w, dim, px, py + 1, pz));
        }
        return true;
    }

    // Crops: ONLY on farmland
    if is_crop_name(bname) {
        return has_below && below_name == "minecraft:farmland";
    }

    // Sugar cane: on existing sugar cane, or on sand/dirt/grass/mud adjacent to water
    if bname == "minecraft:sugar_cane" {
        if !has_below { return false; }
        if below_name == "minecraft:sugar_cane" { return true; }
        return is_sugar_cane_ground_name(below_name) && has_adjacent_water(w, dim, px, py - 1, pz);
    }

    // Cactus: on sand/red_sand/suspicious_sand/cactus with no horizontally adjacent solid blocks or lava
    if bname == "minecraft:cactus" {
        if !has_below { return false; }
        let ground_ok = below_name == "minecraft:sand"
            || below_name == "minecraft:red_sand"
            || below_name == "minecraft:suspicious_sand"
            || below_name == "minecraft:cactus";
        return ground_ok && !has_cactus_blocking_neighbor(w, dim, px, py, pz);
    }

    // Lily pad: on water (or ice/frosted_ice), never submerged inside water or lava
    if bname == "minecraft:lily_pad" {
        if !has_below || blocks::is_fluid(existing) { return false; }
        return (blocks::is_water(below) && !blocks::is_waterlogged(below))
            || below_name == "minecraft:ice"
            || below_name == "minecraft:frosted_ice";
    }

    // Nether wart: ONLY on soul_sand
    if bname == "minecraft:nether_wart" {
        return has_below && below_name == "minecraft:soul_sand";
    }

    // Torches (regular, soul, redstone, copper; standing and wall)
    var place_name: u8[>..] = [];
    blocks::append_name(place_id, place_name);
    if bname == "minecraft:torch"
        || bname == "minecraft:soul_torch"
        || bname == "minecraft:redstone_torch"
        || bname == "minecraft:copper_torch"
        || name_ends_with(place_name, "_wall_torch")
        || place_name == "minecraft:wall_torch" {
        if name_contains(place_name, "wall_torch") {
            if face < 2 || face > 5 { return false; }
            let sup, ok = support_block_for_face(w, dim, px, py, pz, face);
            return ok && brbr_is_solid_face_support_for_face(sup, face);
        }
        return has_below
            && (is_solid_top_support(below)
                || name_ends_with(below_name, "_fence")
                || name_ends_with(below_name, "_wall"));
    }

    // Lanterns: hanging requires non-air/non-fluid block above; standing requires top support below
    if bname == "minecraft:lantern"
        || bname == "minecraft:soul_lantern"
        || name_ends_with(bname, "copper_lantern") {
        var lst: u8[>..] = [];
        blocks::append_canonical_state(place_id, lst);
        if name_contains(lst, "hanging=true") {
            if py >= max_y { return false; }
            let above = world::get_block_dim(w, dim, px, py + 1, pz);
            return !blocks::is_air_like(above) && !blocks::is_fluid(above) && !blocks::is_replaceable(above);
        }
        return has_below
            && (is_solid_top_support(below)
                || name_ends_with(below_name, "_fence")
                || name_ends_with(below_name, "_wall"));
    }

    // Carpets: on any non-air block below (matches vanilla CarpetBlock.canSurvive and crack_support)
    if name_ends_with(bname, "_carpet") {
        return has_below && !blocks::is_air_like(below);
    }

    // Rails: on valid solid top support
    if bname == "minecraft:rail"
        || bname == "minecraft:powered_rail"
        || bname == "minecraft:detector_rail"
        || bname == "minecraft:activator_rail" {
        return has_below && is_solid_top_support(below);
    }

    // Redstone dust, repeaters, comparators: on valid solid top support
    if bname == "minecraft:redstone_wire"
        || bname == "minecraft:repeater"
        || bname == "minecraft:comparator" {
        return has_below && is_solid_top_support(below);
    }

    // Doors: on valid solid top support with replaceable upper half within world height
    if is_door_name(bname) {
        return has_below
            && is_solid_top_support(below)
            && py < max_y
            && blocks::is_replaceable(world::get_block_dim(w, dim, px, py + 1, pz));
    }

    // Beds: on valid solid top support
    if name_ends_with(bname, "_bed") {
        return has_below && is_solid_top_support(below);
    }

    // Pressure plates: on valid solid top support (or fence/wall)
    if name_ends_with(bname, "_pressure_plate") {
        return has_below
            && (is_solid_top_support(below)
                || name_ends_with(below_name, "_fence")
                || name_ends_with(below_name, "_wall"));
    }

    // Buttons & levers: on valid solid supporting face
    if name_ends_with(bname, "_button") || bname == "minecraft:lever" {
        if face == 1 {
            return has_below && is_solid_top_support(below);
        }
        let sup, ok = support_block_for_face(w, dim, px, py, pz, face);
        return ok && brbr_is_solid_face_support_for_face(sup, face);
    }

    // Ladders: ONLY on horizontal solid wall faces (never floor or ceiling)
    if bname == "minecraft:ladder" {
        if face < 2 || face > 5 { return false; }
        let sup, ok = support_block_for_face(w, dim, px, py, pz, face);
        return ok && brbr_is_solid_face_support_for_face(sup, face);
    }

    return true;
}

fn can_place_vanilla_block(
    w:        world::World&,
    px:       i32,
    py:       i32,
    pz:       i32,
    face:     i32,
    bname:    const u8[:],
    place_id: u16,
    existing: u16,
) -> bool {
    return can_place_vanilla_block_dim(w, world::DIM_OVERWORLD, px, py, pz, face, bname, place_id, existing);
}
