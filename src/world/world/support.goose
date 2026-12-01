// Vanilla Java 26.3 neighbor-update order, observer 2-tick pulse trigger helper,
// and block support/survival rules (`can_survive`).
// Zero hardcoded raw block IDs: all block identification uses `blocks::*`.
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
const NEIGHBOR_DIR_WEST:  u8 = 0;
const NEIGHBOR_DIR_EAST:  u8 = 1;
const NEIGHBOR_DIR_DOWN:  u8 = 2;
const NEIGHBOR_DIR_UP:    u8 = 3;
const NEIGHBOR_DIR_NORTH: u8 = 4;
const NEIGHBOR_DIR_SOUTH: u8 = 5;

struct NeighborOffset {
    dir: u8  = 0,
    dx:  i32 = 0,
    dy:  i32 = 0,
    dz:  i32 = 0,
}

struct NeighborPos {
    dim: i32 = 0,
    x:   i32 = 0,
    y:   i32 = 0,
    z:   i32 = 0,
    dir: u8  = 0,
}

fn neighbor_update_order() -> NeighborOffset[6] {
    return [
        NeighborOffset { dir: NEIGHBOR_DIR_WEST, dx: -1, dy: 0, dz: 0 },
        NeighborOffset { dir: NEIGHBOR_DIR_EAST, dx: 1, dy: 0, dz: 0 },
        NeighborOffset { dir: NEIGHBOR_DIR_DOWN, dx: 0, dy: -1, dz: 0 },
        NeighborOffset { dir: NEIGHBOR_DIR_UP, dx: 0, dy: 1, dz: 0 },
        NeighborOffset { dir: NEIGHBOR_DIR_NORTH, dx: 0, dy: 0, dz: -1 },
        NeighborOffset { dir: NEIGHBOR_DIR_SOUTH, dx: 0, dy: 0, dz: 1 },
    ];
}

fn neighbor_dir_opposite(dir: u8) -> u8 {
    if dir == NEIGHBOR_DIR_WEST { return NEIGHBOR_DIR_EAST; }
    if dir == NEIGHBOR_DIR_EAST { return NEIGHBOR_DIR_WEST; }
    if dir == NEIGHBOR_DIR_DOWN { return NEIGHBOR_DIR_UP; }
    if dir == NEIGHBOR_DIR_UP { return NEIGHBOR_DIR_DOWN; }
    if dir == NEIGHBOR_DIR_NORTH { return NEIGHBOR_DIR_SOUTH; }
    return NEIGHBOR_DIR_NORTH;
}

fn neighbor_dir_name(dir: u8) -> const u8[:] {
    if dir == NEIGHBOR_DIR_WEST { return "west"; }
    if dir == NEIGHBOR_DIR_EAST { return "east"; }
    if dir == NEIGHBOR_DIR_DOWN { return "down"; }
    if dir == NEIGHBOR_DIR_UP { return "up"; }
    if dir == NEIGHBOR_DIR_NORTH { return "north"; }
    return "south";
}

fn sup_str_ends_with(s: const u8[:], suf: const u8[:]) -> bool {
    if suf.len == 0 || s.len < suf.len { return false; }
    return s[s.len - suf.len..s.len] == suf;
}

fn sup_str_has_sub(s: const u8[:], sub: const u8[:]) -> bool {
    if sub.len == 0 { return true; }
    if s.len < sub.len { return false; }
    var i: i64 = 0;
    while i + sub.len <= s.len {
        if s[i..i + sub.len] == sub { return true; }
        i++;
    }
    return false;
}

fn neighbor_dir_from_state(st: const u8[:]) -> u8, bool {
    if sup_str_has_sub(st, "facing=west") { return NEIGHBOR_DIR_WEST, true; }
    if sup_str_has_sub(st, "facing=east") { return NEIGHBOR_DIR_EAST, true; }
    if sup_str_has_sub(st, "facing=down") { return NEIGHBOR_DIR_DOWN, true; }
    if sup_str_has_sub(st, "facing=up") { return NEIGHBOR_DIR_UP, true; }
    if sup_str_has_sub(st, "facing=north") { return NEIGHBOR_DIR_NORTH, true; }
    if sup_str_has_sub(st, "facing=south") { return NEIGHBOR_DIR_SOUTH, true; }
    return 0, false;
}

// ============================================================================
// Low-Level Multi-Dimension Block Reads, Light Queries & Raw Mutation
// ============================================================================

// Non-loading multi-dimension block read: never triggers chunk generation.
fn get_block_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u16, bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR, false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return blocks::AIR, false; }
    return chunk::get_block(w.chunks[idx], x - cx * 16, y, z - cz * 16), true;
}

fn get_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u16 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    return chunk::get_block(w.chunks[idx], lx, y, lz);
}

fn get_sky_light_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if dim == DIM_NETHER || dim == DIM_END { return 0; }
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 15; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return 15; }
    return chunk::get_sky_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn get_block_light_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 0; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return 0; }
    return chunk::get_block_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn is_normal_fire_state(state: u16) -> bool {
    if blocks::is_air_like(state) || blocks::is_solid(state) || blocks::is_fluid(state) {
        return false;
    }
    var name: u8[>..] = [];
    blocks::append_name(state, name);
    return name == "minecraft:fire";
}

fn set_block_dim_raw(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) -> bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    let old_state = chunk::get_block(w.chunks[idx], lx, y, lz);
    if old_state == state { return false; }

    chunk::set_block(w.chunks[idx], lx, y, lz, state);
    let bc = BlockChange { dim: dim, x: x, y: y, z: z, old_state: old_state, new_state: state };
    w.block_changes.push(bc);

    // Queue incremental cross-chunk darkness-BFS + propagation-BFS light edit
    if blocks::light_opacity(old_state) != blocks::light_opacity(state)
        || blocks::light_emission(old_state) != blocks::light_emission(state) {
        w.pending_light_edits.push(bc);
    }

    if blocks::has_gravity(state) {
        schedule_tick(w, dim, x, y, z, 2, TICK_KIND_GRAVITY, 0);
    } else if (blocks::is_air_like(state) || blocks::is_fluid(state) || blocks::is_replaceable(state) || !blocks::is_solid(state))
        && y + 1 <= chunk::MAX_Y {
        let above = get_block_dim(w, dim, x, y + 1, z);
        if blocks::has_gravity(above) {
            schedule_tick(w, dim, x, y + 1, z, 2, TICK_KIND_GRAVITY, 0);
        }
    }

    // Schedule vanilla FireBlock tick delay (30 + rand(10)) when normal fire is placed.
    if is_normal_fire_state(state) {
        let fire_delay: i64 = 30 + w.rng_state.rand_int(10);
        schedule_tick_priority(w, dim, x, y, z, fire_delay, TICK_KIND_FIRE, TickPriority.Normal);
    }

    // Schedule fluid ticks for this cell and any loaded adjacent water/lava cells
    // in exact vanilla NeighborUpdater.UPDATE_ORDER (WEST, EAST, DOWN, UP, NORTH, SOUTH).
    let self_fdelay = fluid_tick_delay(dim, state);
    if self_fdelay > 0 {
        schedule_tick(w, dim, x, y, z, self_fdelay, TICK_KIND_FLUID, 0);
    }
    let order = neighbor_update_order();
    for d in 6 {
        let off = order[d];
        let nx = x + off.dx;
        let ny = y + off.dy;
        let nz = z + off.dz;
        let nb, ok_nb = get_block_if_loaded_dim(w, dim, nx, ny, nz);
        if ok_nb {
            let ndelay = fluid_tick_delay(dim, nb);
            if ndelay > 0 {
                schedule_tick(w, dim, nx, ny, nz, ndelay, TICK_KIND_FLUID, 0);
            }
        }
    }
    return true;
}

// ============================================================================
// Shared Vanilla Block Placement Validation Helpers (Java + Bedrock)
// ============================================================================

fn is_farmland_block(id: u16) -> bool {
    return id >= blocks::FARMLAND && id <= blocks::FARMLAND + 7;
}

fn is_sugar_cane_block(id: u16) -> bool {
    return id >= blocks::SUGAR_CANE && id < blocks::SUGAR_CANE + 16;
}

fn is_cactus_block(id: u16) -> bool {
    return id >= blocks::CACTUS && id < blocks::CACTUS + 16;
}

// Vanilla valid soil for saplings, propagules, azaleas, flowers, grasses, ferns, bushes, and sweet berries.
fn is_valid_soil_block(id: u16) -> bool {
    if id == blocks::DIRT || id == blocks::GRASS_BLOCK || is_farmland_block(id) {
        return true;
    }
    if blocks::is_air_like(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:dirt"
        || name == "minecraft:grass_block"
        || name == "minecraft:podzol"
        || name == "minecraft:coarse_dirt"
        || name == "minecraft:rooted_dirt"
        || name == "minecraft:moss_block"
        || name == "minecraft:pale_moss_block"
        || name == "minecraft:mud"
        || name == "minecraft:muddy_mangrove_roots"
        || name == "minecraft:farmland";
}

fn is_terracotta_name(name: const u8[:]) -> bool {
    return name == "minecraft:terracotta" || sup_str_ends_with(name, "_terracotta");
}

fn is_sapling_or_azalea_name(name: const u8[:]) -> bool {
    if name == "minecraft:mangrove_propagule"
        || name == "minecraft:azalea"
        || name == "minecraft:flowering_azalea" {
        return true;
    }
    if sup_str_ends_with(name, "_sapling")
        && name != "minecraft:bamboo_sapling"
        && !sup_str_has_sub(name, "potted_") {
        return true;
    }
    return false;
}

fn is_crop_block_name(name: const u8[:]) -> bool {
    return name == "minecraft:wheat"
        || name == "minecraft:carrots"
        || name == "minecraft:potatoes"
        || name == "minecraft:beetroots"
        || name == "minecraft:melon_stem"
        || name == "minecraft:pumpkin_stem"
        || name == "minecraft:attached_melon_stem"
        || name == "minecraft:attached_pumpkin_stem"
        || name == "minecraft:torchflower_crop"
        || name == "minecraft:pitcher_crop";
}

fn is_plant_ground_name(name: const u8[:]) -> bool {
    return name == "minecraft:short_grass"
        || name == "minecraft:tall_grass"
        || name == "minecraft:fern"
        || name == "minecraft:large_fern"
        || name == "minecraft:bush"
        || name == "minecraft:firefly_bush"
        || name == "minecraft:red_shrub"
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
        || name == "minecraft:sunflower"
        || name == "minecraft:lilac"
        || name == "minecraft:rose_bush"
        || name == "minecraft:peony"
        || name == "minecraft:pink_petals"
        || name == "minecraft:wildflowers"
        || name == "minecraft:pitcher_plant";
}

// Returns true for full-cube sturdy solid blocks (rejects slabs unless double, stairs, fences, walls,
// leaves, glass, doors, trapdoors, carpets, panes, partial blocks, air, and fluids).
fn is_full_solid_block(id: u16) -> bool {
    if !blocks::is_solid(id) || blocks::is_air_like(id) || blocks::is_fluid(id) || blocks::is_leaves(id) {
        return false;
    }
    if id == blocks::STONE || id == blocks::DIRT || id == blocks::GRASS_BLOCK || id == blocks::COBBLESTONE
        || id == blocks::OAK_PLANKS || id == blocks::BEDROCK || id == blocks::SAND || id == blocks::RED_SAND
        || id == blocks::GRAVEL || id == blocks::OAK_LOG || id == blocks::OBSIDIAN || id == blocks::NETHERRACK
        || id == blocks::DEEPSLATE || id == blocks::SNOW_BLOCK || id == blocks::CRAFTING_TABLE
        || id == blocks::FURNACE || id == blocks::FURNACE_LIT || id == blocks::GLOWSTONE
        || id == blocks::END_STONE || id == blocks::MYCELIUM || id == blocks::SOUL_SAND
        || id == blocks::MAGMA_BLOCK {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:sea_lantern" || name == "minecraft:jack_o_lantern" {
        return true;
    }
    if sup_str_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return sup_str_has_sub(st, "type=double");
    }
    if name == "minecraft:snow" {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return sup_str_has_sub(st, "layers=8");
    }
    if sup_str_ends_with(name, "_stairs")
        || sup_str_ends_with(name, "_fence")
        || sup_str_ends_with(name, "_fence_gate")
        || sup_str_ends_with(name, "_wall")
        || sup_str_ends_with(name, "_door")
        || sup_str_ends_with(name, "_trapdoor")
        || sup_str_ends_with(name, "_pane")
        || sup_str_ends_with(name, "_bed")
        || sup_str_ends_with(name, "_carpet")
        || sup_str_ends_with(name, "_pressure_plate")
        || sup_str_ends_with(name, "_button")
        || sup_str_ends_with(name, "_sign")
        || sup_str_ends_with(name, "_banner")
        || sup_str_ends_with(name, "_head")
        || sup_str_ends_with(name, "_skull")
        || sup_str_ends_with(name, "_glass")
        || sup_str_ends_with(name, "_candle")
        || sup_str_ends_with(name, "_anvil")
        || sup_str_ends_with(name, "_chest")
        || sup_str_ends_with(name, "_campfire")
        || sup_str_ends_with(name, "_lantern")
        || sup_str_ends_with(name, "_torch")
        || sup_str_ends_with(name, "_rail")
        || sup_str_ends_with(name, "_cauldron")
        || sup_str_ends_with(name, "_bars")
        || sup_str_ends_with(name, "_chain") {
        return false;
    }
    if name == "minecraft:glass"
        || name == "minecraft:tinted_glass"
        || name == "minecraft:ice"
        || name == "minecraft:frosted_ice"
        || name == "minecraft:cactus"
        || name == "minecraft:farmland"
        || name == "minecraft:dirt_path"
        || name == "minecraft:chest"
        || name == "minecraft:ender_chest"
        || name == "minecraft:trapped_chest"
        || name == "minecraft:enchanting_table"
        || name == "minecraft:anvil"
        || name == "minecraft:brewing_stand"
        || name == "minecraft:cauldron"
        || name == "minecraft:hopper"
        || name == "minecraft:composter"
        || name == "minecraft:lectern"
        || name == "minecraft:grindstone"
        || name == "minecraft:stonecutter"
        || name == "minecraft:bell"
        || name == "minecraft:campfire"
        || name == "minecraft:cake"
        || name == "minecraft:flower_pot"
        || name == "minecraft:iron_bars"
        || name == "minecraft:chain"
        || name == "minecraft:scaffolding"
        || name == "minecraft:end_rod"
        || name == "minecraft:lightning_rod"
        || name == "minecraft:pointed_dripstone"
        || name == "minecraft:amethyst_cluster"
        || name == "minecraft:large_amethyst_bud"
        || name == "minecraft:medium_amethyst_bud"
        || name == "minecraft:small_amethyst_bud"
        || name == "minecraft:dragon_egg"
        || name == "minecraft:beacon"
        || name == "minecraft:conduit"
        || name == "minecraft:daylight_detector"
        || name == "minecraft:decorated_pot"
        || name == "minecraft:bamboo"
        || name == "minecraft:azalea"
        || name == "minecraft:flowering_azalea"
        || name == "minecraft:big_dripleaf"
        || name == "minecraft:sniffer_egg"
        || name == "minecraft:turtle_egg"
        || name == "minecraft:sea_pickle"
        || name == "minecraft:chorus_plant"
        || name == "minecraft:chorus_flower"
        || name == "minecraft:end_portal_frame"
        || name == "minecraft:barrier" {
        return false;
    }
    return true;
}

fn is_sturdy_top_support(id: u16) -> bool {
    if is_full_solid_block(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:hopper" || name == "minecraft:scaffolding" { return true; }
    if sup_str_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return sup_str_has_sub(st, "type=top") || sup_str_has_sub(st, "type=double");
    }
    if sup_str_ends_with(name, "_stairs") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return sup_str_has_sub(st, "half=top");
    }
    if sup_str_ends_with(name, "_trapdoor") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return sup_str_has_sub(st, "half=top") && sup_str_has_sub(st, "open=false");
    }
    return false;
}

fn is_sturdy_bottom_support(id: u16) -> bool {
    if is_full_solid_block(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if sup_str_ends_with(name, "_slab") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return sup_str_has_sub(st, "type=bottom") || sup_str_has_sub(st, "type=double");
    }
    if sup_str_ends_with(name, "_stairs") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return sup_str_has_sub(st, "half=bottom");
    }
    if sup_str_ends_with(name, "_trapdoor") {
        var st: u8[>..] = [];
        blocks::append_canonical_state(id, st);
        return sup_str_has_sub(st, "half=bottom") && sup_str_has_sub(st, "open=false");
    }
    return false;
}

fn is_center_top_support(id: u16) -> bool {
    if is_sturdy_top_support(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return sup_str_ends_with(name, "_fence")
        || sup_str_ends_with(name, "_wall")
        || sup_str_ends_with(name, "_anvil")
        || name == "minecraft:anvil"
        || sup_str_ends_with(name, "_glass")
        || name == "minecraft:glass"
        || name == "minecraft:tinted_glass"
        || name == "minecraft:iron_bars"
        || name == "minecraft:chain"
        || name == "minecraft:end_rod"
        || name == "minecraft:lightning_rod";
}

fn is_center_bottom_support(id: u16) -> bool {
    if is_sturdy_bottom_support(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return sup_str_ends_with(name, "_fence")
        || sup_str_ends_with(name, "_wall")
        || sup_str_ends_with(name, "_glass")
        || name == "minecraft:glass"
        || name == "minecraft:tinted_glass"
        || name == "minecraft:iron_bars"
        || name == "minecraft:chain"
        || name == "minecraft:end_rod"
        || name == "minecraft:lightning_rod";
}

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

    // Fallback to shared placement validation for remaining support-dependent blocks
    // (lanterns, pressure plates, doors, vines, mushrooms, lily pads, nether wart, bamboo).
    return can_place_block_support_dim(w, dim, x, y, z, state, -1);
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
