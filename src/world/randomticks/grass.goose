// Vanilla Java 26.3 SpreadingSnowyDirtBlock (grass_block / mycelium) random-tick logic,
// local raw brightness gating, survival/propagation predicates, and deterministic 48-bit JavaRng wiring.
//
// Public invariants:
// - `GRASS_SPREAD_ATTEMPTS = 4`, `GRASS_SPREAD_MIN_LIGHT = 9`.
// - `tick_spreading_snowy_dirt_world_dim` consumes `w.java_rng` (0 draws on decay or light < 9;
//   exactly 4 x 3 = 12 draws in `(dx, dy, dz)` order when spreading).
// - Strictly loaded-chunk-only neighbor reads; build-ceiling (`y >= chunk::dim_max_y(dim)`) treated as void air above.
namespace randomticks;

import std;
import core.java_rng;
import gameplay.blocks;
import world.chunk;
import world.world;
import world.randomticks.helpers;

const GRASS_SPREAD_ATTEMPTS:  i32 = 4;
const GRASS_SPREAD_MIN_LIGHT: u8  = 9;

// Per-tick cache for `world::sky_darkness(w)` keyed by its exact inputs (daytime, rain, thunder)
// to avoid redundant trigonometric recomputation across grass/mycelium random ticks.
var g_sky_dark_valid:   bool = false;
var g_sky_dark_daytime: i64  = 0;
var g_sky_dark_rain:    f32  = 0.0;
var g_sky_dark_thunder: f32  = 0.0;
var g_sky_dark_val:     i32  = 0;

fn cached_sky_darkness(w: world::World&) -> i32 {
    let dt = w.daytime;
    let rl = w.weather_state.rain_level;
    let tl = w.weather_state.thunder_level;
    if g_sky_dark_valid && g_sky_dark_daytime == dt && g_sky_dark_rain == rl && g_sky_dark_thunder == tl {
        return g_sky_dark_val;
    }
    let d = world::sky_darkness(w);
    g_sky_dark_valid = true;
    g_sky_dark_daytime = dt;
    g_sky_dark_rain = rl;
    g_sky_dark_thunder = tl;
    g_sky_dark_val = d;
    return d;
}

// Vanilla Level.getMaxLocalRawBrightness(pos):
// Overworld: max(max(0, sky_light - sky_darkness), block_light); above world top (y > dim_max_y), sky_light = 15.
// Nether/End: block_light only (no sky light).
// Used by SpreadingSnowyDirtBlock (grass/mycelium spread), which stops spreading at night
// unless block light >= 9 (unlike crops which use raw brightness with skyDarken = 0).
fn max_local_raw_brightness_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::dim_min_y(dim) { return 0; }
    if y > chunk::dim_max_y(dim) {
        if dim != world::DIM_OVERWORLD { return 0; }
        let darken = cached_sky_darkness(w);
        return (if 15 > darken { 15 - darken } else { 0 }) as u8;
    }
    let bl = world::get_block_light_if_loaded_dim(w, dim, x, y, z);
    if dim != world::DIM_OVERWORLD {
        return bl;
    }
    let sl_raw = world::get_sky_light_if_loaded_dim(w, dim, x, y, z);
    if sl_raw <= bl {
        return bl;
    }
    let darken = cached_sky_darkness(w);
    let sl_i32 = sl_raw - darken;
    let sl: u8 = if sl_i32 > 0 { sl_i32 as u8 } else { 0 };
    return if sl > bl { sl } else { bl };
}

fn max_local_raw_brightness(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return max_local_raw_brightness_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Vanilla FluidTags.WATER: pure water (source or flowing), waterlogged blocks, or bubble columns.
fn has_water_fluid(id: u16) -> bool {
    return blocks::is_water(id) || blocks::is_waterlogged(id) || blocks::is_bubble_column(id);
}

// Vanilla FluidState.getAmount() == 8: water/lava source (level 0), falling full fluid (level >= 8),
// waterlogged blocks, or bubble columns. Shallow flowing water/lava (level 1..7) has amount < 8.
fn is_full_fluid(id: u16) -> bool {
    if blocks::is_waterlogged(id) || blocks::is_bubble_column(id) { return true; }
    if id >= blocks::WATER && id <= blocks::WATER + 15 {
        let lvl = id - blocks::WATER;
        return lvl == 0 || lvl >= 8;
    }
    if id >= blocks::LAVA && id <= blocks::LAVA + 15 {
        let lvl = id - blocks::LAVA;
        return lvl == 0 || lvl >= 8;
    }
    return false;
}

// Vanilla SpreadingSnowyDirtBlock.canBeGrass (Java 26.3):
// - Above world build ceiling (y >= MAX_Y) is void air -> always survives.
// - Air-like blocks above always allow survival.
// - 1-layer snow survives; snow layers 2..8 kill grass/mycelium.
// - Full fluid (amount == 8: source/falling water or lava, waterlogged, bubble column) kills grass/mycelium;
//   shallow flowing water/lava (level 1..7) does NOT kill existing grass/mycelium.
// - Light-blocking blocks above (light_opacity >= 15) kill grass/mycelium.
// - Darkness alone (light < 4 with non-occluding block/air above) does NOT kill grass/mycelium in Vanilla Java 26.3.
fn can_be_grass_above(above: u16) -> bool {
    if blocks::is_air_like(above) { return true; }
    if is_snow_layer(above) {
        return snow_layers(above) == 1;
    }
    if is_full_fluid(above) { return false; }
    if blocks::light_opacity(above) >= 15 { return false; }
    return true;
}

fn can_be_grass_at_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if y >= chunk::dim_max_y(dim) { return true; }
    let above, aok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !aok { return true; }
    return can_be_grass_above(above);
}

fn can_be_grass_at(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return can_be_grass_at_dim(w, world::DIM_OVERWORLD, x, y, z);
}

// Vanilla SpreadingSnowyDirtBlock.canPropagate (Java 26.3):
// Target dirt must satisfy canBeGrass AND must not have any water (FluidTags.WATER) directly above.
fn can_propagate_grass_at_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if !can_be_grass_at_dim(w, dim, x, y, z) { return false; }
    if y >= chunk::dim_max_y(dim) { return true; }
    let above, aok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !aok { return false; }
    return !has_water_fluid(above);
}

fn can_propagate_grass_at(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return can_propagate_grass_at_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_spreading_snowy_dirt(id: u16) -> bool {
    return id == blocks::GRASS_BLOCK || id == blocks::GRASS_BLOCK - 1 ||
           id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
}

fn try_spread_grass_target_dim(w: world::World&, dim: i32, spread_base: u16, nx: i32, ny: i32, nz: i32) -> bool {
    let nb, nb_ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
    if !nb_ok || nb != blocks::DIRT { return false; }
    var snowy = false;
    if ny < chunk::dim_max_y(dim) {
        let nabove, na_ok = world::get_block_if_loaded_dim(w, dim, nx, ny + 1, nz);
        if !na_ok || !can_be_grass_above(nabove) || has_water_fluid(nabove) { return false; }
        snowy = is_snowy_top(nabove);
    }
    let placed = if snowy { spread_base - 1 } else { spread_base };
    world::set_block_dim(w, dim, nx, ny, nz, placed);
    return true;
}

// Bit-exact Vanilla Java 26.3 LegacyRandomSource (48-bit LCG) SpreadingSnowyDirtBlock.randomTick:
// 1. If !canBeGrass -> decay to DIRT and return (-1) without consuming RNG.
// 2. If getMaxLocalRawBrightness(pos.above()) < 9 -> return (0) without consuming RNG.
// 3. Otherwise perform exactly 4 spread attempts consuming (dx, dy, dz) =
//    (nextInt(3) - 1, nextInt(5) - 3, nextInt(3) - 1) in order without short-circuiting.
fn tick_spreading_snowy_dirt_java_rng_dim(
    w:   world::World&,
    dim: i32,
    jr:  java_rng::JavaRng&,
    x:   i32,
    y:   i32,
    z:   i32,
    id:  u16,
) -> i32 {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) {
        return 0;
    }
    if !can_be_grass_at_dim(w, dim, x, y, z) {
        world::set_block_dim(w, dim, x, y, z, blocks::DIRT);
        return -1;
    }
    if max_local_raw_brightness_dim(w, dim, x, y + 1, z) < GRASS_SPREAD_MIN_LIGHT {
        return 0;
    }
    let is_mycel = id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
    let spread_base = if is_mycel { blocks::MYCELIUM } else { blocks::GRASS_BLOCK };
    var spread_count: i32 = 0;
    for _ in GRASS_SPREAD_ATTEMPTS {
        let nx = x + java_rng::next_int(jr, 3) - 1;
        let ny = y + java_rng::next_int(jr, 5) - 3;
        let nz = z + java_rng::next_int(jr, 3) - 1;
        if try_spread_grass_target_dim(w, dim, spread_base, nx, ny, nz) {
            spread_count++;
        }
    }
    return spread_count;
}

// Fast-path for callers that already hold the chunk index `cidx` (`base_x = cx*16`, `base_z = cz*16`).
// Eliminates redundant chunk hash lookups while preserving bit-exact `w.java_rng` draws and mutations.
fn tick_spreading_snowy_dirt_world_in_chunk_dim(
    w:      world::World&,
    dim:    i32,
    cidx:   i64,
    base_x: i32,
    base_z: i32,
    x:      i32,
    y:      i32,
    z:      i32,
    id:     u16,
) -> i32 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y || y > max_y {
        return 0;
    }
    if cidx < 0 || cidx >= w.chunks.len || w.chunks[cidx].dim != dim {
        return tick_spreading_snowy_dirt_world_dim(w, dim, x, y, z, id);
    }
    let lx = x - base_x;
    let lz = z - base_z;
    if lx < 0 || lx >= 16 || lz < 0 || lz >= 16 {
        return tick_spreading_snowy_dirt_world_dim(w, dim, x, y, z, id);
    }
    if y < max_y {
        let above = chunk::get_block(w.chunks[cidx], lx, y + 1, lz);
        if !can_be_grass_above(above) {
            world::set_block_dim(w, dim, x, y, z, blocks::DIRT);
            return -1;
        }
        let ab_idx = chunk::block_index(lx, y + 1, lz);
        let bl = chunk::get_block_light_idx(w.chunks[cidx], ab_idx);
        if bl < GRASS_SPREAD_MIN_LIGHT {
            if dim != world::DIM_OVERWORLD {
                return 0;
            }
            let sl_raw = chunk::get_sky_light_idx(w.chunks[cidx], ab_idx);
            if sl_raw < GRASS_SPREAD_MIN_LIGHT {
                return 0;
            }
            let darken = cached_sky_darkness(w);
            if sl_raw - darken < GRASS_SPREAD_MIN_LIGHT {
                return 0;
            }
        }
    } else {
        // Above world top (y == max_y): void air above always survives; sky light = 15 in Overworld.
        if dim != world::DIM_OVERWORLD {
            return 0;
        }
        let darken = cached_sky_darkness(w);
        if 15 - darken < GRASS_SPREAD_MIN_LIGHT {
            return 0;
        }
    }

    let is_mycel = id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
    let spread_base = if is_mycel { blocks::MYCELIUM } else { blocks::GRASS_BLOCK };
    var jr = w.java_rng;
    var spread_count: i32 = 0;
    for _ in GRASS_SPREAD_ATTEMPTS {
        let nx = x + java_rng::next_int(jr, 3) - 1;
        let ny = y + java_rng::next_int(jr, 5) - 3;
        let nz = z + java_rng::next_int(jr, 3) - 1;
        if nx >= base_x && nx < base_x + 16 && nz >= base_z && nz < base_z + 16 {
            if ny < min_y || ny > max_y { continue; }
            let nlx = nx - base_x;
            let nlz = nz - base_z;
            if chunk::get_block(w.chunks[cidx], nlx, ny, nlz) != blocks::DIRT { continue; }
            var snowy = false;
            if ny < max_y {
                let nabove = chunk::get_block(w.chunks[cidx], nlx, ny + 1, nlz);
                if !can_be_grass_above(nabove) || has_water_fluid(nabove) { continue; }
                snowy = is_snowy_top(nabove);
            }
            let placed = if snowy { spread_base - 1 } else { spread_base };
            world::set_block_dim(w, dim, nx, ny, nz, placed);
            spread_count++;
        } else if try_spread_grass_target_dim(w, dim, spread_base, nx, ny, nz) {
            spread_count++;
        }
    }
    w.java_rng = jr;
    return spread_count;
}

// Authoritative World-wired entry point using `w.java_rng` (shared 48-bit LegacyRandomSource).
fn tick_spreading_snowy_dirt_world_dim(
    w:   world::World&,
    dim: i32,
    x:   i32,
    y:   i32,
    z:   i32,
    id:  u16,
) -> i32 {
    var jr = w.java_rng;
    let res = tick_spreading_snowy_dirt_java_rng_dim(w, dim, jr, x, y, z, id);
    w.java_rng = jr;
    return res;
}

// Legacy `rng&` entry point retained for callers passing an explicit Goose `rng`.
fn tick_spreading_snowy_dirt_dim(
    w:   world::World&,
    dim: i32,
    r:   rng&,
    x:   i32,
    y:   i32,
    z:   i32,
    id:  u16,
) -> i32 {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) {
        return 0;
    }
    if !can_be_grass_at_dim(w, dim, x, y, z) {
        world::set_block_dim(w, dim, x, y, z, blocks::DIRT);
        return -1;
    }
    if max_local_raw_brightness_dim(w, dim, x, y + 1, z) < GRASS_SPREAD_MIN_LIGHT {
        return 0;
    }
    let is_mycel = id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
    let spread_base = if is_mycel { blocks::MYCELIUM } else { blocks::GRASS_BLOCK };
    var spread_count: i32 = 0;
    for _ in GRASS_SPREAD_ATTEMPTS {
        let nx = x + (r.rand_int(3) as i32) - 1;
        let ny = y + (r.rand_int(5) as i32) - 3;
        let nz = z + (r.rand_int(3) as i32) - 1;
        if try_spread_grass_target_dim(w, dim, spread_base, nx, ny, nz) {
            spread_count++;
        }
    }
    return spread_count;
}
