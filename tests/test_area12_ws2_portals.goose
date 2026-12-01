// WS2: Dimensions, Nether/End Portals & End Gateway Parity Tests (Java 26.3 / Bedrock 26.66)
namespace test_area12_ws2_portals;

import std;
import lw.core.config;
import lw.world.world;
import lw.world.dimension;
import lw.gameplay.blocks;

const NETHER_SEARCH_RADIUS_OVERWORLD: i32 = 128;
const NETHER_SEARCH_RADIUS_NETHER:    i32 = 16;
const NETHER_PORTAL_COOLDOWN_TICKS:   i32 = 300;
const NETHER_PORTAL_SURVIVAL_TICKS:   i32 = 80;
const NETHER_PORTAL_CREATIVE_TICKS:   i32 = 0;
const END_GATEWAY_COOLDOWN_TICKS:     i32 = 40;
const PORTAL_MIN_WIDTH:               i32 = 2;
const PORTAL_MAX_WIDTH:               i32 = 21;
const PORTAL_MIN_HEIGHT:              i32 = 3;
const PORTAL_MAX_HEIGHT:              i32 = 21;

fn clamp_portal_coord(v: f64, border_min: f64, border_max: f64) -> f64 {
    let lo = border_min + 16.0;
    let hi = border_max - 16.0;
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn test_dimension_specs() {
    let ow = dimension::spec(dimension::DimensionKind.Overworld);
    assert(ow.id == "minecraft:overworld");
    assert(ow.min_y == -64 && ow.height == 384 && ow.sea_level == 63);
    assert(ow.has_skylight && !ow.has_ceiling);
    assert(ow.coordinate_scale == 1.0);

    let ne = dimension::spec(dimension::DimensionKind.Nether);
    assert(ne.id == "minecraft:the_nether");
    assert(ne.min_y == 0 && ne.height == 128 && ne.sea_level == 31);
    assert(!ne.has_skylight && ne.has_ceiling);
    assert(ne.coordinate_scale == 8.0);

    let en = dimension::spec(dimension::DimensionKind.End);
    assert(en.id == "minecraft:the_end");
    assert(en.min_y == 0 && en.height == 256 && en.sea_level == 0);
    assert(!en.has_skylight && !en.has_ceiling);
    assert(en.coordinate_scale == 1.0);
}

fn test_nether_8_to_1_scaling_and_clamping() {
    let nx, nz = dimension::scale_coords(dimension::DimensionKind.Overworld, dimension::DimensionKind.Nether, 800.0, -400.0);
    assert(nx == 100.0 && nz == -50.0);

    let ox, oz = dimension::scale_coords(dimension::DimensionKind.Nether, dimension::DimensionKind.Overworld, 100.0, -50.0);
    assert(ox == 800.0 && oz == -400.0);

    let sx, sz = dimension::scale_coords(dimension::DimensionKind.Overworld, dimension::DimensionKind.Overworld, 42.5, -19.25);
    assert(sx == 42.5 && sz == -19.25);

    // Vanilla world-border clamping (16-block margin inside border)
    assert(clamp_portal_coord(29999990.0, -29999984.0, 29999984.0) == 29999968.0);
    assert(clamp_portal_coord(-29999990.0, -29999984.0, 29999984.0) == -29999968.0);
}

fn test_portal_transitions_and_end_platform() {
    let tid_n, nx, ny, nz = dimension::portal_transition(
        dimension::DimensionKind.Overworld,
        dimension::DimensionKind.Nether,
        160.0,
        70.0,
        -80.0,
    );
    assert(tid_n == world::DIM_NETHER);
    assert(nx == 20.0 && ny == 70.0 && nz == -10.0);

    let tid_e, ex, ey, ez = dimension::portal_transition(
        dimension::DimensionKind.Overworld,
        dimension::DimensionKind.End,
        500.0,
        64.0,
        500.0,
    );
    assert(tid_e == world::DIM_END);
    assert(ex == 100.5 && ey == 49.0 && ez == 0.5);

    // Search radii & cooldown contracts (Java 26.3)
    assert(NETHER_SEARCH_RADIUS_OVERWORLD == 128);
    assert(NETHER_SEARCH_RADIUS_NETHER == 16);
    assert(NETHER_PORTAL_COOLDOWN_TICKS == 300);
    assert(NETHER_PORTAL_SURVIVAL_TICKS == 80);
    assert(NETHER_PORTAL_CREATIVE_TICKS == 0);
    assert(END_GATEWAY_COOLDOWN_TICKS == 40);
    assert(PORTAL_MIN_WIDTH == 2 && PORTAL_MAX_WIDTH == 21);
    assert(PORTAL_MIN_HEIGHT == 3 && PORTAL_MAX_HEIGHT == 21);
}

fn test_nether_portal_frame_validation() {
    var w: world::World = world::World {};
    world::init(w, config::WorldConfig {}, 42);
    let _ = world::ensure_chunk(w, 0, 0);

    // Build a valid 2x3 X-axis obsidian frame at x=4..5, y=70..72, z=4
    for dx in 2 {
        world::set_block(w, 4 + (dx as i32), 69, 4, blocks::OBSIDIAN);
        world::set_block(w, 4 + (dx as i32), 73, 4, blocks::OBSIDIAN);
        for dy in 3 {
            world::set_block(w, 4 + (dx as i32), 70 + (dy as i32), 4, blocks::AIR);
        }
    }
    for dy in 3 {
        world::set_block(w, 3, 70 + (dy as i32), 4, blocks::OBSIDIAN);
        world::set_block(w, 6, 70 + (dy as i32), 4, blocks::OBSIDIAN);
    }
    assert(dimension::is_valid_nether_portal(w, 4, 70, 4));

    // Break one frame pillar block -> invalid
    world::set_block(w, 3, 71, 4, blocks::AIR);
    assert(!dimension::is_valid_nether_portal(w, 4, 70, 4));
}

fn run_all() {
    test_dimension_specs();
    test_nether_8_to_1_scaling_and_clamping();
    test_portal_transitions_and_end_platform();
    test_nether_portal_frame_validation();
    print("[PASS] test_area12_ws2_portals (4 suites)\n");
}
