// Edition-agnostic canonical Minecraft 26.3 block registry (all 35,723 states),
// hardness, light opacity/emission, flags, harvest rules, and placement state resolver.
//
// Public invariants:
// - Canonical block state IDs (`u16`) match the Java 26.3 global state palette (`AIR = 0`); wire palette
//   conversions belong exclusively in `src/protocol/`.
// - Registry metadata (`flags`, hardness, opacity, emission, harvest) is backed by generated tables in
//   `src/native/data/lw_block_table_26_3.c`; out-of-range state IDs fail safely to default/air properties.
namespace blocks;

import std;

// Canonical block state IDs (exact vanilla Minecraft Java 26.3 global state palette).
const AIR:                u16 = 0;
const STONE:              u16 = 1;
const GRANITE:            u16 = 2;
const DIORITE:            u16 = 4;
const ANDESITE:           u16 = 6;
const GRASS_BLOCK:        u16 = 9;    // snowy=false
const DIRT:               u16 = 10;
const COBBLESTONE:        u16 = 14;
const OAK_PLANKS:         u16 = 15;
const BEDROCK:            u16 = 88;
const WATER:              u16 = 89;   // level=0
const LAVA:               u16 = 105;  // level=0
const SAND:               u16 = 121;
const RED_SAND:           u16 = 126;
const GRAVEL:             u16 = 127;
const GOLD_ORE:           u16 = 132;
const IRON_ORE:           u16 = 134;
const COAL_ORE:           u16 = 136;
const OAK_LOG:            u16 = 140;  // axis=y
const OAK_LEAVES:         u16 = 294;  // distance=7, persistent=false, waterlogged=false
const GLASS:              u16 = 661;
const STRAW_BED:          u16 = 2289; // facing=north, occupied=false, part=foot
const SHORT_GRASS:        u16 = 2363;
const RED_SHRUB:          u16 = 2367;
const SEAGRASS:           u16 = 2370;
const TNT:                u16 = 3834; // unstable=false
const POPLAR_SHELF:       u16 = 4741;
const OBSIDIAN:           u16 = 4925;
const TORCH:              u16 = 4926;
const CHEST:              u16 = 5544; // facing=north, type=single, waterlogged=false
const REDSTONE_WIRE:      u16 = 6727; // east=none, north=none, power=0, south=none, west=none
const DIAMOND_ORE:        u16 = 6863;
const CRAFTING_TABLE:     u16 = 6866;
const WHEAT:              u16 = 6867;
const FARMLAND:           u16 = 6875; // moisture=0..7 (6875..6882)
const FURNACE_LIT:        u16 = 6883; // facing=north, lit=true
const FURNACE:            u16 = 6884; // facing=north, lit=false
const REDSTONE_TORCH:     u16 = 8555; // lit=true
const SNOW:               u16 = 8589; // layers=1
const ICE:                u16 = 8597;
const SNOW_BLOCK:         u16 = 8598;
const CACTUS:             u16 = 8599;
const SUGAR_CANE:         u16 = 8617;
const NETHERRACK:         u16 = 8667;
const SOUL_SAND:          u16 = 8668;
const MAGMA_BLOCK:        u16 = 16826;
const BUBBLE_COLUMN_DRAG: u16 = 18651; // drag=true (magma block - pulls down)
const BUBBLE_COLUMN_UP:   u16 = 18652; // drag=false (soul sand - pushes up)
const GLOWSTONE:          u16 = 8686;
const MYCELIUM:           u16 = 10653; // snowy=false
const END_STONE:          u16 = 11211;
const DRAGON_EGG:         u16 = 11212;
const REDSTONE_LAMP_LIT:  u16 = 11213; // lit=true
const REDSTONE_LAMP:      u16 = 11214; // lit=false
const SHELF_MUSHROOM:     u16 = 11227; // age=0..1, facing=north..east (11227..11234)
const ANVIL:              u16 = 12962; // facing=north..east (12962..12965)
const VOID_AIR:           u16 = 18649;
const CAVE_AIR:           u16 = 18650;
const DEEPSLATE:          u16 = 33774; // axis=y
const DECORATED_POT:      u16 = 35452; // cracked=false, facing=north, waterlogged=false

// Per-state bitmask flags returned by flags(id).
const FLAG_SOLID:          u16 = 1 << 0;
const FLAG_FLUID:          u16 = 1 << 1;
const FLAG_WATER:          u16 = 1 << 2;
const FLAG_LAVA:           u16 = 1 << 3;
const FLAG_WATERLOGGED:    u16 = 1 << 4;
const FLAG_REPLACEABLE:    u16 = 1 << 5;
const FLAG_AIR_LIKE:       u16 = 1 << 6;
const FLAG_LEAVES:         u16 = 1 << 7;
const FLAG_CLIMBABLE:      u16 = 1 << 8;
const FLAG_FALL_RESET:     u16 = 1 << 9;
const FLAG_GRAVITY:        u16 = 1 << 10;
const FLAG_REDSTONE_SOLID: u16 = 1 << 11;

fn is_bubble_column(id: u16) -> bool {
    return id == BUBBLE_COLUMN_DRAG || id == BUBBLE_COLUMN_UP;
}

fn is_bubble_up(id: u16) -> bool {
    return id == BUBBLE_COLUMN_UP;
}

fn is_bubble_drag(id: u16) -> bool {
    return id == BUBBLE_COLUMN_DRAG;
}

enum ToolKind {
    None,
    Pickaxe,
    Axe,
    Shovel,
    Sword,
    Shears,
}

struct BlockProps {
    id:             u16,
    name:           u8[..32],
    hardness:       f32,     // -1.0 = unbreakable (bedrock)
    resistance:     f32,
    light_emission: u8,      // 0..15
    light_opacity:  u8,      // 0 = transparent, 15 = opaque
    solid:          bool,
    liquid:         bool,
    gravity:        bool,
    preferred_tool: ToolKind,
    min_tool_tier:  u8,      // 0=hand, 1=wood, 2=stone, 3=iron, 4=diamond, 5=netherite
}

// Native 35,723-state 26.3 lookup FFI (src/native/data/lw_block_table_26_3.c)
extern fn c_state_count() -> i32 = "lw_block_state_count";
extern fn c_name_count() -> i32 = "lw_block_name_count";
extern fn c_cave_air_id() -> u16 = "lw_block_cave_air_id";
extern fn c_void_air_id() -> u16 = "lw_block_void_air_id";
extern fn c_opacity(sid: u16) -> u8 = "lw_block_opacity";
extern fn c_emission(sid: u16) -> u8 = "lw_block_emission";
extern fn c_flags(sid: u16) -> u16 = "lw_block_flags";
extern fn c_hardness(sid: u16) -> f32 = "lw_block_hardness";
extern fn c_resistance(sid: u16) -> f32 = "lw_block_resistance";
extern fn c_preferred_tool(sid: u16) -> u8 = "lw_block_preferred_tool";
extern fn c_min_tier(sid: u16) -> u8 = "lw_block_min_tier";
extern fn c_default_state(sid: u16) -> u16 = "lw_block_default_state";
extern fn c_id_by_name(name: const u8[:]) -> u16 = "lw_block_id_by_name";
extern fn c_id_by_state_str(state_str: const u8[:]) -> i32 = "lw_block_id_by_state_str";
extern fn c_append_name(sid: u16, out: u8[>..]&) = "lw_block_append_name";
extern fn c_append_canonical_state(sid: u16, out: u8[>..]&) = "lw_block_append_canonical_state";
extern fn c_resolve_placement_state(
    block_name: const u8[:],
    yaw:        f32,
    pitch:      f32,
    face:       i32,
    click_x:    f32,
    click_y:    f32,
    click_z:    f32,
) -> u16 = "lw_block_resolve_placement_state";
extern fn c_try_merge_double_slab(
    clicked_sid:     u16,
    held_block_name: const u8[:],
    face:            i32,
    click_y:         f32,
) -> i32 = "lw_block_try_merge_double_slab";
extern fn c_with_lit(sid: u16, lit: bool) -> u16 = "lw_block_with_lit";
extern fn c_biome_id_by_name(name: const u8[:]) -> u8 = "lw_biome_id_by_name";
extern fn c_biome_append_name(id: u8, out: u8[>..]&) = "lw_biome_append_name";

// Native SteelMC dynamic worldgen loader & SWG1 decoder FFI (src/native/lw_steel_bridge.c)
extern fn c_steel_available() -> bool = "lw_steel_available";
extern fn c_steel_init(seed: i64, workers: u32, cache_chunks: u32, deterministic: bool) -> bool = "lw_steel_init";
extern fn c_steel_generate_chunk(cx: i32, cz: i32, out_blocks: u16[:], out_biomes: u8[:]) -> bool = "lw_steel_generate_chunk";
extern fn c_steel_shutdown() = "lw_steel_shutdown";
extern fn c_steel_ctx_create(seed: i64, workers: u32, cache_chunks: u32, deterministic: bool) -> u64 = "lw_steel_ctx_create";
extern fn c_steel_ctx_generate_chunk(handle: u64, cx: i32, cz: i32, out_blocks: u16[:], out_biomes: u8[:]) -> bool = "lw_steel_ctx_generate_chunk";
extern fn c_steel_ctx_destroy(handle: u64) = "lw_steel_ctx_destroy";
extern fn c_steel_async_submit(seed: i64, cx: i32, cz: i32, deterministic: bool) -> bool = "lw_steel_async_submit";
extern fn c_steel_async_poll(out_coords: i32[:], out_blocks: u16[:], out_biomes: u8[:]) -> i32 = "lw_steel_async_poll";
extern fn c_steel_async_reset() = "lw_steel_async_reset";

fn tool_kind_from_u8(v: u8) -> ToolKind {
    return match v {
        1 => ToolKind.Pickaxe,
        2 => ToolKind.Axe,
        3 => ToolKind.Shovel,
        4 => ToolKind.Sword,
        5 => ToolKind.Shears,
        _ => ToolKind.None,
    };
}

fn str_ends_with(hay: const u8[:], suf: const u8[:]) -> bool {
    if suf.len == 0 || hay.len < suf.len { return false; }
    return hay[hay.len - suf.len..hay.len] == suf;
}

fn str_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn is_shelf_mushroom_state(id: u16) -> bool {
    return id >= SHELF_MUSHROOM && id < SHELF_MUSHROOM + 8;
}

fn is_poplar_shelf_state(id: u16) -> bool {
    return id >= 4732 && id <= 4795;
}

fn is_26_3_non_solid_plant(id: u16) -> bool {
    return id == RED_SHRUB || is_shelf_mushroom_state(id);
}

fn state_count() -> i32 { return c_state_count(); }
fn name_count() -> i32 { return c_name_count(); }
fn cave_air_id() -> u16 { return c_cave_air_id(); }
fn void_air_id() -> u16 { return c_void_air_id(); }

fn str_starts_with(hay: const u8[:], pre: const u8[:]) -> bool {
    if pre.len == 0 || hay.len < pre.len { return false; }
    return hay[0..pre.len] == pre;
}

fn is_wood_slab_or_stairs(name: const u8[:]) -> bool {
    return str_starts_with(name, "minecraft:oak_")
        || str_starts_with(name, "minecraft:spruce_")
        || str_starts_with(name, "minecraft:birch_")
        || str_starts_with(name, "minecraft:jungle_")
        || str_starts_with(name, "minecraft:acacia_")
        || str_starts_with(name, "minecraft:dark_oak_")
        || str_starts_with(name, "minecraft:mangrove_")
        || str_starts_with(name, "minecraft:cherry_")
        || str_starts_with(name, "minecraft:pale_oak_")
        || str_starts_with(name, "minecraft:bamboo_")
        || str_starts_with(name, "minecraft:crimson_")
        || str_starts_with(name, "minecraft:warped_")
        || str_starts_with(name, "minecraft:poplar_");
}

fn is_double_slab(id: u16) -> bool {
    var name: u8[>..] = [];
    c_append_name(id, name);
    if !str_ends_with(name, "_slab") { return false; }
    var st: u8[>..] = [];
    c_append_canonical_state(id, st);
    return str_has_sub(st, "type=double");
}

fn preferred_tool(id: u16) -> ToolKind {
    if is_26_3_non_solid_plant(id) { return ToolKind.None; }
    if is_poplar_shelf_state(id) { return ToolKind.Axe; }
    let raw = c_preferred_tool(id);
    if raw != 0 { return tool_kind_from_u8(raw); }
    var name: u8[>..] = [];
    c_append_name(id, name);
    if str_ends_with(name, "_concrete_stairs") || str_ends_with(name, "_concrete_slab") {
        return ToolKind.Pickaxe;
    }
    if str_ends_with(name, "_wool_stairs") || str_ends_with(name, "_wool_slab") || str_ends_with(name, "_cushion") {
        return ToolKind.Shears;
    }
    if str_ends_with(name, "_slab") || str_ends_with(name, "_stairs") {
        if is_wood_slab_or_stairs(name) {
            return ToolKind.Axe;
        }
        return ToolKind.Pickaxe;
    }
    if name == "minecraft:iron_door"
        || name == "minecraft:iron_trapdoor"
        || name == "minecraft:heavy_weighted_pressure_plate"
        || name == "minecraft:light_weighted_pressure_plate" {
        return ToolKind.Pickaxe;
    }
    return ToolKind.None;
}

fn min_tool_tier(id: u16) -> u8 {
    if is_26_3_non_solid_plant(id) { return 0; }
    var name: u8[>..] = [];
    c_append_name(id, name);
    if name == "minecraft:redstone_block" {
        return 1; // Wooden pickaxe or better (vanilla)
    }
    let raw = c_min_tier(id);
    if raw != 0 { return raw; }
    if str_ends_with(name, "_concrete_stairs") || str_ends_with(name, "_concrete_slab") {
        return 1; // Wooden pickaxe or better
    }
    if str_ends_with(name, "_wool_stairs") || str_ends_with(name, "_wool_slab") || str_ends_with(name, "_cushion") {
        return 0;
    }
    if str_ends_with(name, "_slab") || str_ends_with(name, "_stairs") {
        if is_wood_slab_or_stairs(name) {
            return 0;
        }
        if str_has_sub(name, "cut_copper_") {
            return 2; // Stone pickaxe or better
        }
        return 1; // Wooden pickaxe or better
    }
    if name == "minecraft:iron_door"
        || name == "minecraft:iron_trapdoor"
        || name == "minecraft:heavy_weighted_pressure_plate"
        || name == "minecraft:light_weighted_pressure_plate" {
        return 1;
    }
    return 0;
}

fn props(id: u16) -> BlockProps {
    let fl = flags(id);
    var full_name: u8[>..] = [];
    c_append_name(id, full_name);
    var short_name: u8[..32] = [];
    let n = if full_name.len < 32 { full_name.len } else { 32 };
    for i in n { short_name.push(full_name[i]); }
    return BlockProps {
        id:             id,
        name:           short_name,
        hardness:       hardness(id),
        resistance:     c_resistance(id),
        light_emission: c_emission(id),
        light_opacity:  light_opacity(id),
        solid:          (fl & FLAG_SOLID) != 0,
        liquid:         (fl & (FLAG_WATER | FLAG_LAVA)) != 0 && (fl & FLAG_WATERLOGGED) == 0,
        gravity:        (fl & FLAG_GRAVITY) != 0,
        preferred_tool: preferred_tool(id),
        min_tool_tier:  min_tool_tier(id),
    };
}

fn id_by_name(name: const u8[:]) -> u16 { return c_id_by_name(name); }
fn id_by_state_str(state_str: const u8[:]) -> i32 { return c_id_by_state_str(state_str); }
fn append_name(id: u16, out: u8[>..]&) { c_append_name(id, out); }
fn append_canonical_state(id: u16, out: u8[>..]&) { c_append_canonical_state(id, out); }
fn default_state_id(id: u16) -> u16 { return c_default_state(id); }

fn flags(id: u16) -> u16 {
    var fl = c_flags(id);
    if id == RED_SHRUB {
        fl = (fl & ~FLAG_SOLID & ~FLAG_REDSTONE_SOLID) | FLAG_REPLACEABLE;
    } else if is_shelf_mushroom_state(id) {
        fl = fl & ~FLAG_SOLID & ~FLAG_REDSTONE_SOLID;
    }
    return fl;
}
fn is_solid(id: u16) -> bool {
    if is_26_3_non_solid_plant(id) { return false; }
    return (c_flags(id) & FLAG_SOLID) != 0;
}
fn is_air(id: u16) -> bool { return (c_flags(id) & FLAG_AIR_LIKE) != 0; }
fn is_air_like(id: u16) -> bool { return (c_flags(id) & FLAG_AIR_LIKE) != 0; }
fn is_fluid(id: u16) -> bool { return (c_flags(id) & FLAG_FLUID) != 0; }
fn is_water(id: u16) -> bool { return (c_flags(id) & FLAG_WATER) != 0; }
fn is_lava(id: u16) -> bool { return (c_flags(id) & FLAG_LAVA) != 0; }
fn is_waterlogged(id: u16) -> bool { return (c_flags(id) & FLAG_WATERLOGGED) != 0; }
fn is_liquid(id: u16) -> bool {
    let fl = c_flags(id);
    return (fl & (FLAG_WATER | FLAG_LAVA)) != 0 && (fl & FLAG_WATERLOGGED) == 0;
}
fn is_replaceable(id: u16) -> bool {
    if id == RED_SHRUB { return true; }
    return (c_flags(id) & FLAG_REPLACEABLE) != 0;
}
fn is_leaves(id: u16) -> bool { return (c_flags(id) & FLAG_LEAVES) != 0; }
fn is_climbable(id: u16) -> bool { return (c_flags(id) & FLAG_CLIMBABLE) != 0; }
fn is_fall_reset(id: u16) -> bool { return (c_flags(id) & FLAG_FALL_RESET) != 0; }
fn has_gravity(id: u16) -> bool { return (c_flags(id) & FLAG_GRAVITY) != 0; }
fn is_redstone_solid(id: u16) -> bool {
    if is_26_3_non_solid_plant(id) { return false; }
    return (c_flags(id) & FLAG_REDSTONE_SOLID) != 0;
}
// Reused module-level scratch buffers for hot main-thread block property lookups
// (VP-PF03 / VP-W12-04). Separate buffers avoid aliasing across light_opacity() and
// hardness(); both functions are non-reentrant leaf queries (single-threaded tick loop).
var g_op_name:   u8[>..] = [];
var g_op_state:  u8[>..] = [];
var g_hard_name: u8[>..] = [];

fn light_emission(id: u16) -> u8 { return c_emission(id); }
fn light_opacity(id: u16) -> u8 {
    if is_26_3_non_solid_plant(id) { return 0; }
    let op = c_opacity(id);
    if op == 2 {
        g_op_name.clear();
        c_append_name(id, g_op_name);
        if str_ends_with(g_op_name, "_concrete_slab") || str_ends_with(g_op_name, "_wool_slab") || g_op_name == "minecraft:poplar_slab" {
            g_op_state.clear();
            c_append_canonical_state(id, g_op_state);
            return if str_has_sub(g_op_state, "type=double") { 15 } else { 0 };
        }
        if str_ends_with(g_op_name, "_concrete_stairs") || str_ends_with(g_op_name, "_wool_stairs") || g_op_name == "minecraft:poplar_stairs" {
            return 0;
        }
    }
    return op;
}
fn hardness(id: u16) -> f32 {
    if is_26_3_non_solid_plant(id) { return 0.0; }
    if id == DRAGON_EGG { return 3.0; }
    if is_poplar_shelf_state(id) { return 2.0; }
    let h = c_hardness(id);
    if h == 2.0 {
        g_hard_name.clear();
        c_append_name(id, g_hard_name);
        if str_ends_with(g_hard_name, "_concrete_stairs") || str_ends_with(g_hard_name, "_concrete_slab") {
            return 1.8;
        }
        if str_ends_with(g_hard_name, "_wool_stairs") || str_ends_with(g_hard_name, "_wool_slab") || str_ends_with(g_hard_name, "_cushion") {
            return 0.8;
        }
    }
    return h;
}
fn resistance(id: u16) -> f32 { return c_resistance(id); }

fn resolve_placement_state(
    block_name: const u8[:],
    yaw:        f32,
    pitch:      f32,
    face:       i32,
    click_x:    f32,
    click_y:    f32,
    click_z:    f32,
) -> u16 {
    if block_name == "minecraft:vine" || block_name == "vine" {
        // Java minecraft:vine states 10092..10123 encode (east, north, south, up, west)
        // as inverted bits (16, 8, 4, 2, 1), where 10123 is all-false (invisible on Bedrock).
        if face == 0 { return 10121; } // up=true
        if face == 2 { return 10119; } // clicked north face -> solid block is south
        if face == 3 { return 10115; } // clicked south face -> solid block is north
        if face == 4 { return 10107; } // clicked west face -> solid block is east
        if face == 5 { return 10122; } // clicked east face -> solid block is west
        var ynorm = yaw % 360.0;
        if ynorm < 0.0 { ynorm += 360.0; }
        if ynorm >= 45.0 && ynorm < 135.0 { return 10122; }   // facing west -> west=true
        if ynorm >= 135.0 && ynorm < 225.0 { return 10115; }  // facing north -> north=true
        if ynorm >= 225.0 && ynorm < 315.0 { return 10107; }  // facing east -> east=true
        return 10119;                                         // facing south -> south=true
    }
    return c_resolve_placement_state(block_name, yaw, pitch, face, click_x, click_y, click_z);
}

fn try_increment_state_prop(clicked_sid: u16, prop_key: const u8[:], max_val: u8) -> i32 {
    var st: u8[>..] = [];
    append_canonical_state(clicked_sid, st);
    if st.len == 0 || prop_key.len == 0 || st.len < prop_key.len + 1 { return -1; }
    for i in st.len - prop_key.len {
        var matched = true;
        for j in prop_key.len {
            if st[i + j] != prop_key[j] { matched = false; break; }
        }
        if matched {
            let vpos = i + prop_key.len;
            let cur = st[vpos];
            if cur >= '1' && cur < ('0' + max_val) {
                st[vpos] = cur + 1;
                return id_by_state_str(st);
            }
            return -1;
        }
    }
    return -1;
}

fn is_stackable_candle_name(name: const u8[:]) -> bool {
    if name == "minecraft:candle" { return true; }
    // Ends with "_candle" (excludes "*_candle_cake").
    if name.len <= 7 { return false; }
    let suf = "_candle";
    let off = name.len - 7;
    for i in 7 {
        if name[off + i] != suf[i] { return false; }
    }
    return true;
}

fn try_merge_double_slab(clicked_sid: u16, held_block_name: const u8[:], face: i32, click_y: f32) -> i32 {
    var cur_name: u8[>..] = [];
    append_name(clicked_sid, cur_name);
    if cur_name == held_block_name {
        if held_block_name == "minecraft:leaf_litter" {
            return try_increment_state_prop(clicked_sid, "segment_amount=", 4);
        }
        if held_block_name == "minecraft:pink_petals" || held_block_name == "minecraft:wildflowers" {
            return try_increment_state_prop(clicked_sid, "flower_amount=", 4);
        }
        if is_stackable_candle_name(held_block_name) {
            return try_increment_state_prop(clicked_sid, "candles=", 4);
        }
        if held_block_name == "minecraft:sea_pickle" {
            return try_increment_state_prop(clicked_sid, "pickles=", 4);
        }
        if held_block_name == "minecraft:turtle_egg" {
            return try_increment_state_prop(clicked_sid, "eggs=", 4);
        }
        if held_block_name == "minecraft:snow" {
            return try_increment_state_prop(clicked_sid, "layers=", 8);
        }
    }
    return c_try_merge_double_slab(clicked_sid, held_block_name, face, click_y);
}

fn with_lit(sid: u16, lit: bool) -> u16 { return c_with_lit(sid, lit); }
fn biome_id_by_name(name: const u8[:]) -> u8 { return c_biome_id_by_name(name); }
fn append_biome_name(id: u8, out: u8[>..]&) { c_biome_append_name(id, out); }

fn steel_available() -> bool { return c_steel_available(); }
fn steel_init(seed: i64, workers: u32, cache_chunks: u32, deterministic: bool) -> bool {
    return c_steel_init(seed, workers, cache_chunks, deterministic);
}
fn steel_generate_chunk(cx: i32, cz: i32, out_blocks: u16[:], out_biomes: u8[:]) -> bool {
    return c_steel_generate_chunk(cx, cz, out_blocks, out_biomes);
}
fn steel_shutdown() { c_steel_shutdown(); }
fn steel_ctx_create(seed: i64, workers: u32, cache_chunks: u32, deterministic: bool) -> u64 {
    return c_steel_ctx_create(seed, workers, cache_chunks, deterministic);
}
fn steel_ctx_generate_chunk(handle: u64, cx: i32, cz: i32, out_blocks: u16[:], out_biomes: u8[:]) -> bool {
    return c_steel_ctx_generate_chunk(handle, cx, cz, out_blocks, out_biomes);
}
fn steel_ctx_destroy(handle: u64) { c_steel_ctx_destroy(handle); }
fn steel_async_submit(seed: i64, cx: i32, cz: i32, deterministic: bool) -> bool {
    return c_steel_async_submit(seed, cx, cz, deterministic);
}
fn steel_async_poll(out_coords: i32[:], out_blocks: u16[:], out_biomes: u8[:]) -> i32 {
    return c_steel_async_poll(out_coords, out_blocks, out_biomes);
}
fn steel_async_reset() { c_steel_async_reset(); }

fn can_harvest(id: u16, tool: ToolKind, tier: u8) -> bool {
    let h = hardness(id);
    if h < 0.0 { return false; }
    let min_t = min_tool_tier(id);
    if min_t == 0 { return true; }
    let pref = preferred_tool(id);
    let kind_ok = match pref {
        None => true,
        Pickaxe => match tool { Pickaxe => true, _ => false },
        Axe => match tool { Axe => true, _ => false },
        Shovel => match tool { Shovel => true, _ => false },
        Sword => match tool { Sword => true, _ => false },
        Shears => match tool { Shears => true, _ => false },
    };
    return kind_ok && tier >= min_t;
}

// Vanilla break time in ticks (20 ticks = 1 second). Returns -1 if unbreakable, 1 if instant.
fn break_ticks(id: u16, tool: ToolKind, tier: u8, speed_mult: f32) -> i32 {
    let h = hardness(id) as f64;
    if !is_finite(h) || h < 0.0 { return -1; }
    if h == 0.0 { return 1; }
    let harvestable = can_harvest(id, tool, tier);
    let divisor = if harvestable { 30.0 } else { 100.0 };
    let pref = preferred_tool(id);
    let tool_matches = match pref {
        Pickaxe => match tool { Pickaxe => true, _ => false },
        Axe => match tool { Axe => true, _ => false },
        Shovel => match tool { Shovel => true, _ => false },
        Sword => match tool { Sword => true, _ => false },
        Shears => match tool { Shears => true, _ => false },
        None => false,
    };
    let mult = speed_mult as f64;
    let spd = if tool_matches && is_finite(mult) && mult > 1.0 { mult } else { 1.0 };
    let dmg_per_tick = spd / h / divisor;
    if !is_finite(dmg_per_tick) { return if dmg_per_tick > 0.0 { 1 } else { -1 }; }
    if dmg_per_tick <= 0.0 { return -1; }
    if dmg_per_tick >= 1.0 { return 1; }
    let raw = 1.0 / dmg_per_tick;
    if !is_finite(raw) || raw >= 2147483647.0 { return 2147483647; }
    let fl = raw as i32;
    if raw - fl > 0.000001 {
        return fl + 1;
    }
    return if fl < 1 { 1 } else { fl };
}

// Returns true for 2-block-tall plants whose paired upper/lower half must clear together on break.
fn is_double_plant(block_id: u16) -> bool {
    var name: u8[>..] = [];
    append_name(block_id, name);
    if name == "minecraft:pitcher_crop" {
        // pitcher_crop is 1 block tall at age=0..2 (odd lower states 16781, 16783, 16785)
        // and 2 blocks tall at age=3..4 (16786..16789) or any half=upper state (even 16780..16784).
        return (block_id >= 16786 && block_id <= 16789)
            || (block_id >= 16780 && block_id <= 16785 && (block_id & 1) == 0);
    }
    return name == "minecraft:tall_grass"
        || name == "minecraft:large_fern"
        || name == "minecraft:sunflower"
        || name == "minecraft:lilac"
        || name == "minecraft:rose_bush"
        || name == "minecraft:peony"
        || name == "minecraft:tall_seagrass"
        || name == "minecraft:pitcher_plant"
        || name == "minecraft:small_dripleaf";
}
