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

// Exact Java 26.3 <-> Bedrock 26.66 (Protocol 2225) vine state ranges:
// Java minecraft:vine states 10092..10123 encode (east, north, south, up, west) as inverted bits (16, 8, 4, 2, 1).
// Bedrock minecraft:vine runtime IDs 4046..4061 encode vine_direction_bits (0..15): south=1, west=2, north=4, east=8.
const JAVA_VINE_MIN: u16 = 10092;
const JAVA_VINE_MAX: u16 = 10123;
const BR_VINE_BASE:  u32 = 4046;

// Exact Java 26.3 minecraft:light_gray_glazed_terracotta (16979..16982: north, south, west, east)
// <-> Bedrock 26.66 minecraft:silver_glazed_terracotta (6060..6065: facing_direction 0..5; 2=north..5=east).
const JAVA_LIGHT_GRAY_GLAZED_TERRACOTTA_MIN: u16 = 16979;
const JAVA_LIGHT_GRAY_GLAZED_TERRACOTTA_MAX: u16 = 16982;
const BR_SILVER_GLAZED_TERRACOTTA_MIN:       u32 = 6060;
const BR_SILVER_GLAZED_TERRACOTTA_NORTH:     u32 = 6062;
const BR_SILVER_GLAZED_TERRACOTTA_MAX:       u32 = 6065;

// Returns true if canonical Java 26.3 state is any of the 22 door blocks with hinge=right.
// All 22 Java doors occupy 64 contiguous states each where ((state - block_min) & 4) != 0 encodes hinge=right,
// and all 22 Bedrock 26.66 doors occupy 32 contiguous RIDs where +16 sets door_hinge_bit=1.
fn is_java_door_right_hinge(canonical: u16) -> bool {
    if canonical >= 7243 && canonical <= 7306 { return ((canonical - 7243) & 4) != 0; }     // oak_door
    if canonical >= 8465 && canonical <= 8528 { return ((canonical - 8465) & 4) != 0; }     // iron_door
    if canonical >= 15971 && canonical <= 16610 { return ((canonical - 15971) & 4) != 0; }  // spruce..bamboo doors (10)
    if canonical >= 24871 && canonical <= 24998 { return ((canonical - 24871) & 4) != 0; }  // crimson, warped doors (2)
    if canonical >= 31853 && canonical <= 32364 { return ((canonical - 31853) & 4) != 0; }  // all 8 copper doors
    return false;
}

// Returns true if Bedrock 26.66 runtime_id is in the door_hinge_bit=1 half (base+16..base+31) of any of the 22 doors.
fn is_bedrock_door_right_hinge(rid: u32) -> bool {
    return (rid >= 94 && rid <= 109)       // warped_door (78..109)
        || (rid >= 1968 && rid <= 1983)    // bamboo_door (1952..1983)
        || (rid >= 3289 && rid <= 3304)    // pale_oak_door (3273..3304)
        || (rid >= 7416 && rid <= 7431)    // wooden_door / oak_door (7400..7431)
        || (rid >= 9203 && rid <= 9218)    // crimson_door (9187..9218)
        || (rid >= 10199 && rid <= 10214)  // cherry_door (10183..10214)
        || (rid >= 10634 && rid <= 10649)  // acacia_door (10618..10649)
        || (rid >= 10687 && rid <= 10702)  // iron_door (10671..10702)
        || (rid >= 11813 && rid <= 11828)  // spruce_door (11797..11828)
        || (rid >= 11859 && rid <= 11874)  // exposed_copper_door (11843..11874)
        || (rid >= 13582 && rid <= 13597)  // waxed_exposed_copper_door (13566..13597)
        || (rid >= 14790 && rid <= 14805)  // dark_oak_door (14774..14805)
        || (rid >= 16254 && rid <= 16269)  // waxed_oxidized_copper_door (16238..16269)
        || (rid >= 16388 && rid <= 16403)  // copper_door (16372..16403)
        || (rid >= 16952 && rid <= 16967)  // poplar_door (16936..16967)
        || (rid >= 17880 && rid <= 17895)  // jungle_door (17864..17895)
        || (rid >= 18442 && rid <= 18457)  // mangrove_door (18426..18457)
        || (rid >= 18481 && rid <= 18496)  // weathered_copper_door (18465..18496)
        || (rid >= 20029 && rid <= 20044)  // waxed_weathered_copper_door (20013..20044)
        || (rid >= 20135 && rid <= 20150)  // birch_door (20119..20150)
        || (rid >= 22341 && rid <= 22356)  // waxed_copper_door (22325..22356)
        || (rid >= 23939 && rid <= 23954); // oxidized_copper_door (23923..23954)
}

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
    if canonical >= JAVA_VINE_MIN && canonical <= JAVA_VINE_MAX {
        let off = (canonical - JAVA_VINE_MIN) as u32;
        var bits: u32 = 0;
        if (off & 4) == 0 { bits = bits | 1; }  // south -> bit 0
        if (off & 1) == 0 { bits = bits | 2; }  // west  -> bit 1
        if (off & 8) == 0 { bits = bits | 4; }  // north -> bit 2
        if (off & 16) == 0 { bits = bits | 8; } // east  -> bit 3
        return BR_VINE_BASE + bits;
    }
    if canonical >= JAVA_LIGHT_GRAY_GLAZED_TERRACOTTA_MIN && canonical <= JAVA_LIGHT_GRAY_GLAZED_TERRACOTTA_MAX {
        return BR_SILVER_GLAZED_TERRACOTTA_NORTH + (canonical - JAVA_LIGHT_GRAY_GLAZED_TERRACOTTA_MIN);
    }
    let rid = c_java_to_bedrock_rid(canonical);
    if is_java_door_right_hinge(canonical) {
        return rid + 16;
    }
    return rid;
}

fn bedrock_to_canonical(runtime_id: u32) -> u16 {
    if runtime_id >= BR_VINE_BASE && runtime_id <= BR_VINE_BASE + 15 {
        let bits = runtime_id - BR_VINE_BASE;
        if bits == 0 {
            return JAVA_VINE_MIN + 29; // up=true only (ceiling vine)
        }
        var off: u16 = 31;
        if (bits & 8) != 0 { off = off & 15; } // east=true (clear bit 4)
        if (bits & 4) != 0 { off = off & 23; } // north=true (clear bit 3)
        if (bits & 1) != 0 { off = off & 27; } // south=true (clear bit 2)
        if (bits & 2) != 0 { off = off & 30; } // west=true (clear bit 0)
        return JAVA_VINE_MIN + off;
    }
    if runtime_id >= BR_SILVER_GLAZED_TERRACOTTA_MIN && runtime_id <= BR_SILVER_GLAZED_TERRACOTTA_MAX {
        if runtime_id >= BR_SILVER_GLAZED_TERRACOTTA_NORTH {
            return JAVA_LIGHT_GRAY_GLAZED_TERRACOTTA_MIN + (runtime_id - BR_SILVER_GLAZED_TERRACOTTA_NORTH) as u16;
        }
        return JAVA_LIGHT_GRAY_GLAZED_TERRACOTTA_MIN;
    }
    if is_bedrock_door_right_hinge(runtime_id) {
        return c_bedrock_rid_to_java(runtime_id - 16) + 4;
    }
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
