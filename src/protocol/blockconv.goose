// Bidirectional Canonical (Java 26.3) <-> Bedrock 26.66 (Protocol 2225)
// block/biome/item converter and baked Protocol 2225 wire assets.
namespace blockconv;

import std;
import gameplay.blocks;

// Exact Bedrock 26.66 (Protocol 2225, FNV-sorted) runtime IDs for core palette blocks.
const BR_AIR:            u32 = 18894;
const BR_STONE:          u32 = 3317;
const BR_GRASS_BLOCK:    u32 = 16313;
const BR_DIRT:           u32 = 14825;
const BR_COBBLESTONE:    u32 = 6797;
const BR_OAK_PLANKS:     u32 = 21899;
const BR_BEDROCK:        u32 = 19770;
const BR_WATER:          u32 = 14122;
const BR_LAVA:           u32 = 8773;
const BR_SAND:           u32 = 9807;
const BR_GRAVEL:         u32 = 23919;
const BR_GOLD_ORE:       u32 = 4084;
const BR_IRON_ORE:       u32 = 11794;
const BR_COAL_ORE:       u32 = 9891;
const BR_OAK_LOG:        u32 = 1899;
const BR_OAK_LEAVES:     u32 = 3596;
const BR_GLASS:          u32 = 17896;
const BR_OBSIDIAN:       u32 = 2587;
const BR_TORCH:          u32 = 3876;
const BR_CHEST:          u32 = 20183;
const BR_DIAMOND_ORE:    u32 = 10489;
const BR_CRAFTING_TABLE: u32 = 15558;
const BR_FURNACE:        u32 = 22611;
const BR_FURNACE_LIT:    u32 = 20799;
const BR_SNOW_BLOCK:     u32 = 9806;
const BR_CACTUS:         u32 = 19539;
const BR_SUGAR_CANE:     u32 = 16839;
const BR_NETHERRACK:     u32 = 19939;
const BR_SOUL_SAND:      u32 = 14874;
const BR_GLOWSTONE:      u32 = 9287;
const BR_END_STONE:      u32 = 9184;
const BR_ICE:            u32 = 18893;
const BR_SHORT_GRASS:    u32 = 18720;
const BR_TNT:            u32 = 18912;
const BR_GRANITE:        u32 = 284;
const BR_DIORITE:        u32 = 525;
const BR_ANDESITE:       u32 = 3315;
const BR_DEEPSLATE:      u32 = 1633;

// Native Protocol 2225 LUT & pre-encoded wire asset FFI (src/native/data/lw_bedrock_26_66_data.c)
extern fn c_java_to_bedrock_rid(java_state: u16) -> u32 = "lw_br2225_java_to_bedrock_rid";
extern fn c_bedrock_rid_to_java(bedrock_rid: u32) -> u16 = "lw_br2225_bedrock_rid_to_java";
extern fn c_java_is_waterlogged(java_state: u16) -> bool = "lw_br2225_java_is_waterlogged";
extern fn c_bedrock_blocks_light(bedrock_rid: u32) -> bool = "lw_br2225_bedrock_blocks_light";
extern fn c_java_biome_to_bedrock(java_biome: u8) -> u32 = "lw_br2225_java_biome_to_bedrock";
extern fn c_java_item_to_bedrock(java_item_id: u16) -> i32 = "lw_br2225_java_item_to_bedrock";
extern fn c_bedrock_item_to_java(bedrock_rid: i32) -> u16 = "lw_br2225_bedrock_item_to_java";
extern fn c_still_water_rid() -> u32 = "lw_br2225_still_water_rid";
extern fn c_air_rid() -> u32 = "lw_br2225_air_rid";
extern fn c_rid_count() -> i32 = "lw_br2225_rid_count";
extern fn c_custom_blocks_len() -> i64 = "lw_br2225_custom_blocks_len";
extern fn c_append_custom_blocks(out: u8[>..]&) = "lw_br2225_append_custom_blocks";
extern fn c_item_registry_len() -> i64 = "lw_br2225_item_registry_len";
extern fn c_append_item_registry(out: u8[>..]&) = "lw_br2225_append_item_registry";
extern fn c_skin_geometry_len() -> i64 = "lw_br2225_skin_geometry_len";
extern fn c_append_skin_geometry(out: u8[>..]&) = "lw_br2225_append_skin_geometry";
extern fn c_skin_resource_patch_len() -> i64 = "lw_br2225_skin_resource_patch_len";
extern fn c_append_skin_resource_patch(out: u8[>..]&) = "lw_br2225_append_skin_resource_patch";

fn canonical_to_java(canonical: u16) -> i32 {
    return canonical;
}

fn java_to_canonical(java_state: i32) -> u16 {
    if java_state < 0 || java_state >= blocks::state_count() { return blocks::AIR; }
    return java_state as u16;
}

fn canonical_to_bedrock(canonical: u16) -> u32 {
    return c_java_to_bedrock_rid(canonical);
}

fn bedrock_to_canonical(runtime_id: u32) -> u16 {
    return c_bedrock_rid_to_java(runtime_id);
}

fn bedrock_is_waterlogged(canonical: u16) -> bool {
    return c_java_is_waterlogged(canonical);
}

fn bedrock_blocks_light(runtime_id: u32) -> bool {
    return c_bedrock_blocks_light(runtime_id);
}

fn java_biome_to_bedrock(java_biome: u8) -> u32 {
    return c_java_biome_to_bedrock(java_biome);
}

fn java_item_to_bedrock(java_item_id: u16) -> i32 {
    return c_java_item_to_bedrock(java_item_id);
}

fn bedrock_item_to_java(bedrock_rid: i32) -> u16 {
    return c_bedrock_item_to_java(bedrock_rid);
}

fn still_water_rid() -> u32 { return c_still_water_rid(); }
fn air_rid() -> u32 { return c_air_rid(); }
fn bedrock_rid_count() -> i32 { return c_rid_count(); }

fn custom_blocks_len() -> i64 { return c_custom_blocks_len(); }
fn append_custom_blocks(out: u8[>..]&) { c_append_custom_blocks(out); }

fn item_registry_len() -> i64 { return c_item_registry_len(); }
fn append_item_registry(out: u8[>..]&) { c_append_item_registry(out); }

fn skin_geometry_len() -> i64 { return c_skin_geometry_len(); }
fn append_skin_geometry(out: u8[>..]&) { c_append_skin_geometry(out); }

fn skin_resource_patch_len() -> i64 { return c_skin_resource_patch_len(); }
fn append_skin_resource_patch(out: u8[>..]&) { c_append_skin_resource_patch(out); }
