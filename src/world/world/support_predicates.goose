// Vanilla Java 26.3 neighbor-update order, observer 2-tick pulse trigger helper,
// and block support/survival rules (`can_survive`).
// Zero hardcoded raw block IDs: all block identification uses `blocks::*`.
//
// Public invariants:
// - `neighbor_update_order()` is fixed to `[WEST, EAST, DOWN, UP, NORTH, SOUTH]` (`0..5`), matching Java 26.3 `NeighborUpdater.UPDATE_ORDER`.
// - `neighbor_dir_opposite` is an involution over `0..5`.
namespace world;

import std;
import core.java_rng;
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

fn neighbor_dir_cw(dir: u8) -> u8 {
    if dir == NEIGHBOR_DIR_NORTH { return NEIGHBOR_DIR_EAST; }
    if dir == NEIGHBOR_DIR_EAST { return NEIGHBOR_DIR_SOUTH; }
    if dir == NEIGHBOR_DIR_SOUTH { return NEIGHBOR_DIR_WEST; }
    if dir == NEIGHBOR_DIR_WEST { return NEIGHBOR_DIR_NORTH; }
    return dir;
}

fn neighbor_dir_ccw(dir: u8) -> u8 {
    if dir == NEIGHBOR_DIR_NORTH { return NEIGHBOR_DIR_WEST; }
    if dir == NEIGHBOR_DIR_WEST { return NEIGHBOR_DIR_SOUTH; }
    if dir == NEIGHBOR_DIR_SOUTH { return NEIGHBOR_DIR_EAST; }
    if dir == NEIGHBOR_DIR_EAST { return NEIGHBOR_DIR_NORTH; }
    return dir;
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
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return blocks::AIR, false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return blocks::AIR, false; }
    return chunk::get_block(w.chunks[idx], x - cx * 16, y, z - cz * 16), true;
}

// Non-loading multi-dimension block read returning AIR when the target chunk is not yet loaded.
fn get_block_or_air_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u16 {
    let b, _ = get_block_if_loaded_dim(w, dim, x, y, z);
    return b;
}

fn get_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u16 {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return blocks::AIR; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    return chunk::get_block(w.chunks[idx], lx, y, lz);
}

fn get_sky_light_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if dim != DIM_OVERWORLD { return 0; }
    if y < chunk::MIN_Y { return 0; }
    if y > chunk::MAX_Y { return 15; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 || idx >= w.chunks.len { return 15; }
    return chunk::get_sky_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn get_block_light_if_loaded_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return 0; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return 0; }
    return chunk::get_block_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

var g_sp_name_buf:  u8[>..] = [];
var g_sp_state_buf: u8[>..] = [];

fn is_normal_fire_state(state: u16) -> bool {
    if blocks::is_air_like(state) || blocks::is_solid(state) || blocks::is_fluid(state) {
        return false;
    }
    g_sp_name_buf.clear();
    blocks::append_name(state, g_sp_name_buf);
    return g_sp_name_buf == "minecraft:fire";
}

const MAX_PENDING_LIGHT_EDITS: i64 = 65536;

fn set_block_dim_raw(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) -> bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return false; }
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

    // Queue incremental cross-chunk darkness-BFS + propagation-BFS light edit.
    // Cap queue growth under block-edit storms; fall back to full-chunk dirty_light recompute on overflow.
    if blocks::light_opacity(old_state) != blocks::light_opacity(state)
        || blocks::light_emission(old_state) != blocks::light_emission(state) {
        if w.pending_light_edits.len < MAX_PENDING_LIGHT_EDITS {
            w.pending_light_edits.push(bc);
        } else {
            w.chunks[idx].light_dirty = true;
            queue_dirty_light(w, dim, cx, cz);
        }
    }

    if blocks::has_gravity(state) {
        schedule_tick(w, dim, x, y, z, 2, TICK_KIND_GRAVITY, 0);
    } else if (blocks::is_air_like(state) || blocks::is_fluid(state) || blocks::is_replaceable(state) || !blocks::is_solid(state))
        && y + 1 <= chunk::dim_max_y(dim) {
        let above = get_block_dim(w, dim, x, y + 1, z);
        if blocks::has_gravity(above) {
            schedule_tick(w, dim, x, y + 1, z, 2, TICK_KIND_GRAVITY, 0);
        }
    }

    // Schedule vanilla FireBlock tick delay (30 + nextInt(10)) using World's 48-bit LegacyRandomSource
    // when normal fire is newly placed (skip silent age increments where old_state is already normal fire; tick_world re-schedules).
    if is_normal_fire_state(state) && !is_normal_fire_state(old_state) {
        let fire_delay: i64 = 30 + (java_rng::next_int(w.java_rng, 10) as i64);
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
    g_sp_name_buf.clear();
    blocks::append_name(id, g_sp_name_buf);
    return g_sp_name_buf == "minecraft:dirt"
        || g_sp_name_buf == "minecraft:grass_block"
        || g_sp_name_buf == "minecraft:podzol"
        || g_sp_name_buf == "minecraft:coarse_dirt"
        || g_sp_name_buf == "minecraft:rooted_dirt"
        || g_sp_name_buf == "minecraft:moss_block"
        || g_sp_name_buf == "minecraft:pale_moss_block"
        || g_sp_name_buf == "minecraft:mud"
        || g_sp_name_buf == "minecraft:muddy_mangrove_roots"
        || g_sp_name_buf == "minecraft:farmland";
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
    g_sp_name_buf.clear();
    blocks::append_name(id, g_sp_name_buf);
    if g_sp_name_buf == "minecraft:sea_lantern" || g_sp_name_buf == "minecraft:jack_o_lantern" {
        return true;
    }
    if sup_str_ends_with(g_sp_name_buf, "_slab") {
        g_sp_state_buf.clear();
        blocks::append_canonical_state(id, g_sp_state_buf);
        return sup_str_has_sub(g_sp_state_buf, "type=double");
    }
    if g_sp_name_buf == "minecraft:snow" {
        g_sp_state_buf.clear();
        blocks::append_canonical_state(id, g_sp_state_buf);
        return sup_str_has_sub(g_sp_state_buf, "layers=8");
    }
    if sup_str_ends_with(g_sp_name_buf, "_stairs")
        || sup_str_ends_with(g_sp_name_buf, "_fence")
        || sup_str_ends_with(g_sp_name_buf, "_fence_gate")
        || sup_str_ends_with(g_sp_name_buf, "_wall")
        || sup_str_ends_with(g_sp_name_buf, "_door")
        || sup_str_ends_with(g_sp_name_buf, "_trapdoor")
        || sup_str_ends_with(g_sp_name_buf, "_pane")
        || sup_str_ends_with(g_sp_name_buf, "_bed")
        || sup_str_ends_with(g_sp_name_buf, "_carpet")
        || sup_str_ends_with(g_sp_name_buf, "_pressure_plate")
        || sup_str_ends_with(g_sp_name_buf, "_button")
        || sup_str_ends_with(g_sp_name_buf, "_sign")
        || sup_str_ends_with(g_sp_name_buf, "_banner")
        || sup_str_ends_with(g_sp_name_buf, "_head")
        || sup_str_ends_with(g_sp_name_buf, "_skull")
        || sup_str_ends_with(g_sp_name_buf, "_glass")
        || sup_str_ends_with(g_sp_name_buf, "_candle")
        || sup_str_ends_with(g_sp_name_buf, "_anvil")
        || sup_str_ends_with(g_sp_name_buf, "_chest")
        || sup_str_ends_with(g_sp_name_buf, "_campfire")
        || sup_str_ends_with(g_sp_name_buf, "_lantern")
        || sup_str_ends_with(g_sp_name_buf, "_torch")
        || sup_str_ends_with(g_sp_name_buf, "_rail")
        || sup_str_ends_with(g_sp_name_buf, "_cauldron")
        || sup_str_ends_with(g_sp_name_buf, "_bars")
        || sup_str_ends_with(g_sp_name_buf, "_chain") {
        return false;
    }
    if g_sp_name_buf == "minecraft:glass"
        || g_sp_name_buf == "minecraft:tinted_glass"
        || g_sp_name_buf == "minecraft:ice"
        || g_sp_name_buf == "minecraft:frosted_ice"
        || g_sp_name_buf == "minecraft:cactus"
        || g_sp_name_buf == "minecraft:farmland"
        || g_sp_name_buf == "minecraft:dirt_path"
        || g_sp_name_buf == "minecraft:chest"
        || g_sp_name_buf == "minecraft:ender_chest"
        || g_sp_name_buf == "minecraft:trapped_chest"
        || g_sp_name_buf == "minecraft:enchanting_table"
        || g_sp_name_buf == "minecraft:anvil"
        || g_sp_name_buf == "minecraft:brewing_stand"
        || g_sp_name_buf == "minecraft:cauldron"
        || g_sp_name_buf == "minecraft:hopper"
        || g_sp_name_buf == "minecraft:composter"
        || g_sp_name_buf == "minecraft:lectern"
        || g_sp_name_buf == "minecraft:grindstone"
        || g_sp_name_buf == "minecraft:stonecutter"
        || g_sp_name_buf == "minecraft:bell"
        || g_sp_name_buf == "minecraft:campfire"
        || g_sp_name_buf == "minecraft:cake"
        || g_sp_name_buf == "minecraft:flower_pot"
        || g_sp_name_buf == "minecraft:iron_bars"
        || g_sp_name_buf == "minecraft:chain"
        || g_sp_name_buf == "minecraft:scaffolding"
        || g_sp_name_buf == "minecraft:end_rod"
        || g_sp_name_buf == "minecraft:lightning_rod"
        || g_sp_name_buf == "minecraft:pointed_dripstone"
        || g_sp_name_buf == "minecraft:amethyst_cluster"
        || g_sp_name_buf == "minecraft:large_amethyst_bud"
        || g_sp_name_buf == "minecraft:medium_amethyst_bud"
        || g_sp_name_buf == "minecraft:small_amethyst_bud"
        || g_sp_name_buf == "minecraft:dragon_egg"
        || g_sp_name_buf == "minecraft:beacon"
        || g_sp_name_buf == "minecraft:conduit"
        || g_sp_name_buf == "minecraft:daylight_detector"
        || g_sp_name_buf == "minecraft:decorated_pot"
        || g_sp_name_buf == "minecraft:bamboo"
        || g_sp_name_buf == "minecraft:azalea"
        || g_sp_name_buf == "minecraft:flowering_azalea"
        || g_sp_name_buf == "minecraft:big_dripleaf"
        || g_sp_name_buf == "minecraft:sniffer_egg"
        || g_sp_name_buf == "minecraft:turtle_egg"
        || g_sp_name_buf == "minecraft:sea_pickle"
        || g_sp_name_buf == "minecraft:chorus_plant"
        || g_sp_name_buf == "minecraft:chorus_flower"
        || g_sp_name_buf == "minecraft:end_portal_frame"
        || g_sp_name_buf == "minecraft:honey_block"
        || g_sp_name_buf == "minecraft:barrier" {
        return false;
    }
    return true;
}

// Vanilla Java 26.3 StairBlock.getShape -> SupportType.FULL (Block.isFaceFull) on horizontal `face_dir`:
// - shape=straight:    full face is `facing`
// - shape=inner_right: full faces are `facing` and `cw(facing)`
// - shape=inner_left:  full faces are `facing` and `ccw(facing)`
// - shape=outer_left / outer_right: no full horizontal face
// Identical for half=bottom and half=top (INVERT_Y preserves full vertical faces).
fn is_stair_sturdy_side_face(id: u16, face_dir: u8) -> bool {
    if face_dir == NEIGHBOR_DIR_UP || face_dir == NEIGHBOR_DIR_DOWN { return false; }
    g_sp_state_buf.clear();
    blocks::append_canonical_state(id, g_sp_state_buf);
    let facing, ok = neighbor_dir_from_state(g_sp_state_buf);
    if !ok { return false; }
    if sup_str_has_sub(g_sp_state_buf, "shape=straight") {
        return face_dir == facing;
    }
    if sup_str_has_sub(g_sp_state_buf, "shape=inner_right") {
        return face_dir == facing || face_dir == neighbor_dir_cw(facing);
    }
    if sup_str_has_sub(g_sp_state_buf, "shape=inner_left") {
        return face_dir == facing || face_dir == neighbor_dir_ccw(facing);
    }
    return false;
}

fn is_sturdy_top_support(id: u16) -> bool {
    if is_full_solid_block(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    g_sp_name_buf.clear();
    blocks::append_name(id, g_sp_name_buf);
    if g_sp_name_buf == "minecraft:hopper" || g_sp_name_buf == "minecraft:scaffolding" { return true; }
    if sup_str_ends_with(g_sp_name_buf, "_slab") {
        g_sp_state_buf.clear();
        blocks::append_canonical_state(id, g_sp_state_buf);
        return sup_str_has_sub(g_sp_state_buf, "type=top") || sup_str_has_sub(g_sp_state_buf, "type=double");
    }
    if sup_str_ends_with(g_sp_name_buf, "_stairs") {
        g_sp_state_buf.clear();
        blocks::append_canonical_state(id, g_sp_state_buf);
        return sup_str_has_sub(g_sp_state_buf, "half=top");
    }
    if sup_str_ends_with(g_sp_name_buf, "_trapdoor") {
        g_sp_state_buf.clear();
        blocks::append_canonical_state(id, g_sp_state_buf);
        return sup_str_has_sub(g_sp_state_buf, "half=top") && sup_str_has_sub(g_sp_state_buf, "open=false");
    }
    return false;
}

fn is_sturdy_bottom_support(id: u16) -> bool {
    if is_full_solid_block(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    g_sp_name_buf.clear();
    blocks::append_name(id, g_sp_name_buf);
    if sup_str_ends_with(g_sp_name_buf, "_slab") {
        g_sp_state_buf.clear();
        blocks::append_canonical_state(id, g_sp_state_buf);
        return sup_str_has_sub(g_sp_state_buf, "type=bottom") || sup_str_has_sub(g_sp_state_buf, "type=double");
    }
    if sup_str_ends_with(g_sp_name_buf, "_stairs") {
        g_sp_state_buf.clear();
        blocks::append_canonical_state(id, g_sp_state_buf);
        return sup_str_has_sub(g_sp_state_buf, "half=bottom");
    }
    if sup_str_ends_with(g_sp_name_buf, "_trapdoor") {
        g_sp_state_buf.clear();
        blocks::append_canonical_state(id, g_sp_state_buf);
        return sup_str_has_sub(g_sp_state_buf, "half=bottom") && sup_str_has_sub(g_sp_state_buf, "open=false");
    }
    return false;
}

fn is_center_top_support(id: u16) -> bool {
    if is_sturdy_top_support(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    g_sp_name_buf.clear();
    blocks::append_name(id, g_sp_name_buf);
    return sup_str_ends_with(g_sp_name_buf, "_fence")
        || sup_str_ends_with(g_sp_name_buf, "_wall")
        || sup_str_ends_with(g_sp_name_buf, "_anvil")
        || g_sp_name_buf == "minecraft:anvil"
        || sup_str_ends_with(g_sp_name_buf, "_glass")
        || g_sp_name_buf == "minecraft:glass"
        || g_sp_name_buf == "minecraft:tinted_glass"
        || g_sp_name_buf == "minecraft:iron_bars"
        || g_sp_name_buf == "minecraft:chain"
        || g_sp_name_buf == "minecraft:end_rod"
        || g_sp_name_buf == "minecraft:lightning_rod";
}

fn is_center_bottom_support(id: u16) -> bool {
    if is_sturdy_bottom_support(id) { return true; }
    if blocks::is_air_like(id) || blocks::is_fluid(id) || !blocks::is_solid(id) { return false; }
    g_sp_name_buf.clear();
    blocks::append_name(id, g_sp_name_buf);
    return sup_str_ends_with(g_sp_name_buf, "_fence")
        || sup_str_ends_with(g_sp_name_buf, "_wall")
        || sup_str_ends_with(g_sp_name_buf, "_glass")
        || g_sp_name_buf == "minecraft:glass"
        || g_sp_name_buf == "minecraft:tinted_glass"
        || g_sp_name_buf == "minecraft:iron_bars"
        || g_sp_name_buf == "minecraft:chain"
        || g_sp_name_buf == "minecraft:end_rod"
        || g_sp_name_buf == "minecraft:lightning_rod";
}
