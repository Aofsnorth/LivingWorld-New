// Bidirectional Canonical (Java 26.3) <-> Bedrock 1.26.50/26.52 (Protocol 2193)
// block/biome/item converter and baked Protocol 2193 wire assets (Dragonfly v0.11.5).
namespace blockconv;

import std;
import gameplay.blocks;

// Exact Bedrock 1.26.50 / 26.52 (Protocol 2193, FNV-sorted) runtime IDs for core palette blocks.
const BR_AIR:            u32 = 17025;
const BR_STONE:          u32 = 3317;
const BR_GRASS_BLOCK:    u32 = 14944;
const BR_DIRT:           u32 = 13456;
const BR_COBBLESTONE:    u32 = 6777;
const BR_OAK_PLANKS:     u32 = 20030;
const BR_BEDROCK:        u32 = 17901;
const BR_WATER:          u32 = 12753;
const BR_LAVA:           u32 = 7473;
const BR_SAND:           u32 = 8507;
const BR_GRAVEL:         u32 = 22050;
const BR_GOLD_ORE:       u32 = 4084;
const BR_IRON_ORE:       u32 = 10488;
const BR_COAL_ORE:       u32 = 8591;
const BR_OAK_LOG:        u32 = 1899;
const BR_OAK_LEAVES:     u32 = 3596;
const BR_GLASS:          u32 = 16031;
const BR_OBSIDIAN:       u32 = 2587;
const BR_TORCH:          u32 = 3876;
const BR_CHEST:          u32 = 18316;
const BR_DIAMOND_ORE:    u32 = 9183;
const BR_CRAFTING_TABLE: u32 = 14189;
const BR_FURNACE:        u32 = 20744;
const BR_FURNACE_LIT:    u32 = 18932;
const BR_SNOW_BLOCK:     u32 = 8506;
const BR_CACTUS:         u32 = 17670;
const BR_SUGAR_CANE:     u32 = 15470;
const BR_NETHERRACK:     u32 = 18070;
const BR_SOUL_SAND:      u32 = 13505;
const BR_GLOWSTONE:      u32 = 7987;
const BR_END_STONE:      u32 = 7884;
const BR_ICE:            u32 = 17024;
const BR_SHORT_GRASS:    u32 = 16851;
const BR_TNT:            u32 = 17043;
const BR_GRANITE:        u32 = 284;
const BR_DIORITE:        u32 = 525;
const BR_ANDESITE:       u32 = 3315;
const BR_DEEPSLATE:      u32 = 1633;

// Native Protocol 2193 LUT & pre-encoded wire asset FFI (src/native/data/lw_bedrock_26_50_data.c)
extern fn c_java_to_bedrock_rid(java_state: u16) -> u32 = "lw_br2193_java_to_bedrock_rid";
extern fn c_bedrock_rid_to_java(bedrock_rid: u32) -> u16 = "lw_br2193_bedrock_rid_to_java";
extern fn c_java_is_waterlogged(java_state: u16) -> bool = "lw_br2193_java_is_waterlogged";
extern fn c_bedrock_blocks_light(bedrock_rid: u32) -> bool = "lw_br2193_bedrock_blocks_light";
extern fn c_java_biome_to_bedrock(java_biome: u8) -> u32 = "lw_br2193_java_biome_to_bedrock";
extern fn c_java_item_to_bedrock(java_item_id: u16) -> i32 = "lw_br2193_java_item_to_bedrock";
extern fn c_bedrock_item_to_java(bedrock_rid: i32) -> u16 = "lw_br2193_bedrock_item_to_java";
extern fn c_still_water_rid() -> u32 = "lw_br2193_still_water_rid";
extern fn c_air_rid() -> u32 = "lw_br2193_air_rid";
extern fn c_rid_count() -> i32 = "lw_br2193_rid_count";
extern fn c_custom_blocks_len() -> i64 = "lw_br2193_custom_blocks_len";
extern fn c_append_custom_blocks(out: u8[>..]&) = "lw_br2193_append_custom_blocks";
extern fn c_item_registry_len() -> i64 = "lw_br2193_item_registry_len";
extern fn c_append_item_registry(out: u8[>..]&) = "lw_br2193_append_item_registry";
extern fn c_skin_geometry_len() -> i64 = "lw_br2193_skin_geometry_len";
extern fn c_append_skin_geometry(out: u8[>..]&) = "lw_br2193_append_skin_geometry";
extern fn c_skin_resource_patch_len() -> i64 = "lw_br2193_skin_resource_patch_len";
extern fn c_append_skin_resource_patch(out: u8[>..]&) = "lw_br2193_append_skin_resource_patch";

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
