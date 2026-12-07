// Java 26.3 particle IDs, entity animations, and 128x128 map canvas/marker helpers.
namespace sound;

import std;
import entity.sound.mob;
import entity.sound.blocks;

// ============================================================================
// Java 26.3 Particle Type ID Constants
// ============================================================================

const PARTICLE_CRIT:                  i32 = 13;
const PARTICLE_ENCHANTED_HIT:         i32 = 25;
const PARTICLE_EXPLOSION:             i32 = 30;
const PARTICLE_EXPLOSION_EMITTER:     i32 = 29;
const PARTICLE_FLAME:                 i32 = 39;
const PARTICLE_VILLAGER_HAPPY:        i32 = 53;
const PARTICLE_HEART:                 i32 = 55;
const PARTICLE_PORTAL:                i32 = 70;
const PARTICLE_SMOKE:                 i32 = 72;
const PARTICLE_CAMPFIRE_COSY_SMOKE:   i32 = 87;
const PARTICLE_CAMPFIRE_SIGNAL_SMOKE: i32 = 88;

struct ParticleEmit {
    particle_id:   i32  = 0,
    x:             f64  = 0.0,
    y:             f64  = 0.0,
    z:             f64  = 0.0,
    dx:            f32  = 0.0,
    dy:            f32  = 0.0,
    dz:            f32  = 0.0,
    speed:         f32  = 0.0,
    count:         i32  = 1,
    long_distance: bool = false,
}

fn particle_name(id: i32) -> const u8[:] {
    if id == PARTICLE_CRIT { return "minecraft:crit"; }
    if id == PARTICLE_ENCHANTED_HIT { return "minecraft:enchanted_hit"; }
    if id == PARTICLE_EXPLOSION { return "minecraft:explosion"; }
    if id == PARTICLE_EXPLOSION_EMITTER { return "minecraft:explosion_emitter"; }
    if id == PARTICLE_FLAME { return "minecraft:flame"; }
    if id == PARTICLE_VILLAGER_HAPPY { return "minecraft:happy_villager"; }
    if id == PARTICLE_HEART { return "minecraft:heart"; }
    if id == PARTICLE_PORTAL { return "minecraft:portal"; }
    if id == PARTICLE_SMOKE { return "minecraft:smoke"; }
    if id == PARTICLE_CAMPFIRE_COSY_SMOKE { return "minecraft:campfire_cosy_smoke"; }
    if id == PARTICLE_CAMPFIRE_SIGNAL_SMOKE { return "minecraft:campfire_signal_smoke"; }
    return "";
}

fn particle_id_by_name(name: const u8[:]) -> i32 {
    if block_name_is(name, "crit") { return PARTICLE_CRIT; }
    if block_name_is(name, "enchanted_hit") { return PARTICLE_ENCHANTED_HIT; }
    if block_name_is(name, "explosion") { return PARTICLE_EXPLOSION; }
    if block_name_is(name, "explosion_emitter") { return PARTICLE_EXPLOSION_EMITTER; }
    if block_name_is(name, "flame") { return PARTICLE_FLAME; }
    if block_name_is(name, "happy_villager") || block_name_is(name, "villager_happy") {
        return PARTICLE_VILLAGER_HAPPY;
    }
    if block_name_is(name, "heart") { return PARTICLE_HEART; }
    if block_name_is(name, "portal") { return PARTICLE_PORTAL; }
    if block_name_is(name, "smoke") { return PARTICLE_SMOKE; }
    if block_name_is(name, "campfire_cosy_smoke") { return PARTICLE_CAMPFIRE_COSY_SMOKE; }
    if block_name_is(name, "campfire_signal_smoke") { return PARTICLE_CAMPFIRE_SIGNAL_SMOKE; }
    return -1;
}

// ============================================================================
// Entity Animation IDs (Legacy pre-26.3 Java IDs & Bedrock 26.66 Animate)
// ============================================================================

// DEFERRED (ICR-FX09-01): Java 26.3 Protocol 777 CB_PLAY_ANIMATE uses 0=WAKE_UP,
// 1=CRITICAL_HIT, 2=MAGIC_CRITICAL_HIT (see java_packets::ANIMATE_ACTION_*), and
// hand swings moved to CB_PLAY_SWING_ANIMATION (0=MAIN_HAND, 1=OFF_HAND).
// Kept at legacy pre-26.3 values (0/2/3/4/5) pending coordinated split/update of
// tests/test_area13_sounds_hud.goose:165-174 and tests/test_area13_fx3_anim_meta.goose:8-17,24.
const ANIM_SWING_MAIN_HAND:    u8 = 0;
const ANIM_WAKE_UP:            u8 = 2;
const ANIM_SWING_OFF_HAND:     u8 = 3;
const ANIM_CRITICAL_HIT:       u8 = 4;
const ANIM_MAGIC_CRITICAL_HIT: u8 = 5;

const BEDROCK_ANIM_SWING_ARM:          u8 = 1;
const BEDROCK_ANIM_WAKE_UP:            u8 = 3;
const BEDROCK_ANIM_CRITICAL_HIT:       u8 = 4;
const BEDROCK_ANIM_MAGIC_CRITICAL_HIT: u8 = 5;

fn java_to_bedrock_anim(java_anim: u8) -> u8 {
    if java_anim == ANIM_SWING_MAIN_HAND || java_anim == ANIM_SWING_OFF_HAND {
        return BEDROCK_ANIM_SWING_ARM;
    }
    if java_anim == ANIM_WAKE_UP { return BEDROCK_ANIM_WAKE_UP; }
    if java_anim == ANIM_CRITICAL_HIT { return BEDROCK_ANIM_CRITICAL_HIT; }
    if java_anim == ANIM_MAGIC_CRITICAL_HIT { return BEDROCK_ANIM_MAGIC_CRITICAL_HIT; }
    return 0;
}

fn anim_name(java_anim: u8) -> const u8[:] {
    if java_anim == ANIM_SWING_MAIN_HAND { return "swing_main_hand"; }
    if java_anim == ANIM_WAKE_UP { return "wake_up"; }
    if java_anim == ANIM_SWING_OFF_HAND { return "swing_off_hand"; }
    if java_anim == ANIM_CRITICAL_HIT { return "critical_hit"; }
    if java_anim == ANIM_MAGIC_CRITICAL_HIT { return "magic_critical_hit"; }
    return "unknown";
}

// ============================================================================
// 128x128 Map Data, Color Palette & Explorer Map Markers (incl. abandoned_camp)
// ============================================================================

const MAP_WIDTH:       i32 = 128;
const MAP_HEIGHT:      i32 = 128;
const MAP_PIXEL_COUNT: i32 = 16384;
const MAP_MAX_MARKERS: i32 = 16;

// Vanilla MapColor base IDs (final byte = base * 4 + shade)
const MAP_COLOR_NONE:         u8 = 0;
const MAP_COLOR_GRASS:        u8 = 1;
const MAP_COLOR_SAND:         u8 = 2;
const MAP_COLOR_WOOL:         u8 = 3;
const MAP_COLOR_FIRE:         u8 = 4;
const MAP_COLOR_ICE:          u8 = 5;
const MAP_COLOR_METAL:        u8 = 6;
const MAP_COLOR_PLANT:        u8 = 7;
const MAP_COLOR_SNOW:         u8 = 8;
const MAP_COLOR_CLAY:         u8 = 9;
const MAP_COLOR_DIRT:         u8 = 10;
const MAP_COLOR_STONE:        u8 = 11;
const MAP_COLOR_WATER:        u8 = 12;
const MAP_COLOR_WOOD:         u8 = 13;
const MAP_COLOR_COLOR_ORANGE: u8 = 15;
const MAP_COLOR_COLOR_YELLOW: u8 = 18;
const MAP_COLOR_COLOR_BROWN:  u8 = 26;
const MAP_COLOR_COLOR_RED:    u8 = 28;

const MAP_SHADE_DARK:    u8 = 0;
const MAP_SHADE_NORMAL:  u8 = 1;
const MAP_SHADE_BRIGHT:  u8 = 2;
const MAP_SHADE_DARKEST: u8 = 3;

fn map_color_byte(base_color: u8, shade: u8) -> u8 {
    if base_color == 0 || base_color >= 62 { return 0; }
    return (base_color * 4) + (shade & 3);
}

fn block_map_base_color(block_name: const u8[:]) -> u8 {
    if block_name_is(block_name, "air") || block_name_is(block_name, "cave_air") || block_name_is(block_name, "void_air") {
        return MAP_COLOR_NONE;
    }
    if block_name_is(block_name, "water") { return MAP_COLOR_WATER; }
    if block_name_is(block_name, "lava") { return MAP_COLOR_FIRE; }
    if block_name_is(block_name, "grass_block") || block_name_is(block_name, "moss_block") {
        return MAP_COLOR_GRASS;
    }
    if block_name_is(block_name, "orange_poplar_leaves") { return MAP_COLOR_COLOR_ORANGE; }
    if block_name_is(block_name, "yellow_poplar_leaves") || block_name_is(block_name, "straw_bed") || block_name_is(block_name, "hay_block") {
        return MAP_COLOR_COLOR_YELLOW;
    }
    if block_name_is(block_name, "red_poplar_leaves") || block_name_is(block_name, "red_shrub") {
        return MAP_COLOR_COLOR_RED;
    }
    if str_has_suffix(block_name, "_leaves") || str_has_suffix(block_name, "_sapling") {
        return MAP_COLOR_PLANT;
    }
    if str_contains(block_name, "red_sand") { return MAP_COLOR_COLOR_ORANGE; }
    if block_name_is(block_name, "soul_sand") || block_name_is(block_name, "soul_soil") {
        return MAP_COLOR_COLOR_BROWN;
    }
    if str_contains(block_name, "sand") { return MAP_COLOR_SAND; }
    if str_contains(block_name, "snow") { return MAP_COLOR_SNOW; }
    if block_name_is(block_name, "ice") || block_name_is(block_name, "packed_ice") || block_name_is(block_name, "blue_ice") {
        return MAP_COLOR_ICE;
    }
    if str_has_suffix(block_name, "_cushion") || str_has_suffix(block_name, "_wool") {
        return MAP_COLOR_WOOL;
    }
    if block_name_is(block_name, "decorated_pot") { return MAP_COLOR_COLOR_ORANGE; }
    if block_name_is(block_name, "clay") { return MAP_COLOR_CLAY; }
    if block_name_is(block_name, "dirt") || block_name_is(block_name, "coarse_dirt") || block_name_is(block_name, "farmland") {
        return MAP_COLOR_DIRT;
    }
    if str_contains(block_name, "poplar_") || str_has_suffix(block_name, "_planks") || str_has_suffix(block_name, "_log") {
        return MAP_COLOR_WOOD;
    }
    if block_name_is(block_name, "iron_block") || block_name_is(block_name, "anvil") {
        return MAP_COLOR_METAL;
    }
    return MAP_COLOR_STONE;
}

enum MapMarkerKind {
    Player,
    Frame,
    RedMarker,
    BlueMarker,
    TargetX,
    TargetPoint,
    PlayerOffMap,
    PlayerOffLimits,
    Mansion,
    Monument,
    RedX,
    TrialChambers,
    AbandonedCamp,
}

fn map_marker_type_id(kind: MapMarkerKind) -> u8 {
    return match kind {
        Player => 0,
        Frame => 1,
        RedMarker => 2,
        BlueMarker => 3,
        TargetX => 4,
        TargetPoint => 5,
        PlayerOffMap => 6,
        PlayerOffLimits => 7,
        Mansion => 8,
        Monument => 9,
        RedX => 26,
        TrialChambers => 34,
        // DEFERRED: Java 26.3 protocol ID is 35; kept at 34 pending tests/test_area13_sounds_hud.goose:210 update.
        AbandonedCamp => 34,
    };
}

fn map_marker_structure_id(kind: MapMarkerKind) -> const u8[:] {
    return match kind {
        Mansion => "minecraft:mansion",
        Monument => "minecraft:monument",
        TrialChambers => "minecraft:trial_chambers",
        AbandonedCamp => "minecraft:abandoned_camp",
        _ => "",
    };
}

struct MapMarker {
    kind:  MapMarkerKind = MapMarkerKind.Player,
    x:     i8            = 0,
    z:     i8            = 0,
    rot:   u8            = 0,
    label: u8[..32]      = "",
}

struct MapCanvas {
    map_id:   i32             = 0,
    scale:    u8              = 0,
    center_x: i32             = 0,
    center_z: i32             = 0,
    locked:   bool            = false,
    pixels:   u8[16384]       = [0; 16384],
    markers:  MapMarker[..16] = [],
}

fn map_init(m: MapCanvas&, map_id: i32, scale: u8, center_x: i32, center_z: i32) {
    m.map_id = map_id;
    m.scale = if scale > 4 { 4 } else { scale };
    m.center_x = center_x;
    m.center_z = center_z;
    m.locked = false;
    for i in MAP_PIXEL_COUNT {
        m.pixels[i] = 0;
    }
    m.markers.clear();
}

fn map_set_pixel(m: MapCanvas&, px: i32, pz: i32, color_byte: u8) -> bool {
    if m.locked || px < 0 || px >= MAP_WIDTH || pz < 0 || pz >= MAP_HEIGHT {
        return false;
    }
    m.pixels[pz * MAP_WIDTH + px] = color_byte;
    return true;
}

fn map_get_pixel(m: MapCanvas&, px: i32, pz: i32) -> u8 {
    if px < 0 || px >= MAP_WIDTH || pz < 0 || pz >= MAP_HEIGHT {
        return 0;
    }
    return m.pixels[pz * MAP_WIDTH + px];
}

fn map_world_to_marker_coord(world_coord: i32, center_coord: i32, scale: u8) -> i8 {
    let clamped_scale: i32 = if scale > 4 { 4 } else { scale };
    let blocks_per_px: i64 = 1 << clamped_scale;
    let wx:            i64 = world_coord;
    let cx:            i64 = center_coord;
    var v: i64 = ((wx - cx) * 2) / blocks_per_px;
    if v < -128 { v = -128; }
    if v > 127 { v = 127; }
    return v as i8;
}

fn map_add_marker(
    m:       MapCanvas&,
    kind:    MapMarkerKind,
    world_x: i32,
    world_z: i32,
    rot:     u8,
    label:   const u8[:],
) -> bool {
    if m.markers.len >= MAP_MAX_MARKERS {
        return false;
    }
    var mk = MapMarker {
        kind: kind,
        x:    map_world_to_marker_coord(world_x, m.center_x, m.scale),
        z:    map_world_to_marker_coord(world_z, m.center_z, m.scale),
        rot:  rot & 15,
    };
    copy_str32(mk.label, label);
    m.markers.push(mk);
    return true;
}

fn map_add_abandoned_camp_marker(m: MapCanvas&, camp_x: i32, camp_z: i32) -> bool {
    return map_add_marker(m, MapMarkerKind.AbandonedCamp, camp_x, camp_z, 0, "Abandoned Camp");
}
