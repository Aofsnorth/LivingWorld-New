// Bidirectional Canonical (Java 26.3) <-> Bedrock 26.66 (Protocol 2225)
// block/biome/item converter and baked Protocol 2225 wire assets.
//
// Invariants:
// - All canonical block state IDs come from Java 26.3 (DataVersion 5023) and all Bedrock runtime
//   IDs match FNV-sorted Bedrock 26.66 (Protocol 2225) tables generated in `src/native/data/`.
// - Bit-packed multi-state families (stairs, vines, glazed terracotta, hanging signs, 22 door
//   types) preserve orientation, hinge, and waterlogging invariants across round-trips.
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

// Bedrock 26.66 (Protocol 2225) light_block_0..15 runtime IDs (exact FNV-sorted values).
const BR_LIGHT_RIDS: u32[16] = [
    3272, 3271, 3270, 3269, 3268, 3267, 3266, 3265,
    3264, 3263, 18518, 18519, 18516, 18517, 18520, 18521,
];

// Bedrock 26.66 *_standing_sign base RIDs in Java order (6923..7242, 32 states each):
// spruce, birch, acacia, cherry, jungle, dark_oak, pale_oak, mangrove, poplar, bamboo.
const BR_STANDING_SIGN_BASES: u32[10] = [
    19948, 13, 18065, 15567, 16916, 20983, 18926, 9824, 4094, 20711,
];

// Bedrock 26.66 *_hanging_sign base RIDs in Java wall_hanging_sign order (8335..8438, 8 states each):
// oak, spruce, birch, acacia, cherry, jungle, dark_oak, pale_oak, mangrove, poplar, crimson, warped, bamboo.
const BR_HANGING_SIGN_BASES: u32[13] = [
    12078, 15037, 2872, 5493, 564, 8789, 6107, 13648, 15621, 4859, 20238, 16442, 11319,
];

fn map_java_stairs_to_bedrock(off: u16, br_base: u32) -> u32 {
    if off >= 80 { return br_base; }
    let facing_idx = off / 20; // 0=north, 1=south, 2=west, 3=east
    let rem = off % 20;
    let upside_down: u32 = if rem < 10 { 1 } else { 0 };
    let shape = ((rem % 10) / 2) as u32;
    let weirdo = (3 - facing_idx) as u32; // east=0, west=1, south=2, north=3
    return br_base + shape * 8 + upside_down * 4 + weirdo;
}

fn map_bedrock_stairs_to_java(off: u32, java_base: u16) -> u16 {
    if off >= 40 { return blocks::AIR; }
    let shape = (off / 8) as u16;
    let rem = off % 8;
    let upside_down = rem / 4;
    let weirdo = (rem % 4) as u16;
    let facing_idx = 3 - weirdo;
    let half_off: u16 = if upside_down == 1 { 0 } else { 10 };
    return java_base + facing_idx * 20 + half_off + shape * 2 + 1; // waterlogged=false
}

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
    if canonical >= blocks::state_count() { return blocks::AIR; }
    return canonical;
}

fn java_to_canonical(java_state: i32) -> u16 {
    if java_state < 0 || java_state >= blocks::state_count() { return blocks::AIR; }
    return java_state as u16;
}

fn canonical_to_bedrock_renamed(canonical: u16) -> u32, bool {
    // 1. Renamed stair families (240 states)
    if canonical >= 7335 && canonical <= 7414 {
        return map_java_stairs_to_bedrock(canonical - 7335, 7090), true; // cobblestone_stairs -> stone_stairs
    }
    if canonical >= 14561 && canonical <= 14640 {
        return map_java_stairs_to_bedrock(canonical - 14561, 1399), true; // prismarine_brick_stairs -> prismarine_bricks_stairs
    }
    if canonical >= 19053 && canonical <= 19132 {
        return map_java_stairs_to_bedrock(canonical - 19053, 18372), true; // end_stone_brick_stairs -> end_brick_stairs
    }
    // 2. stone_slab (15249..15254) -> normal_stone_slab / normal_stone_double_slab
    if canonical >= 15249 && canonical <= 15254 {
        let off = canonical - 15249;
        if off < 2 { return 9746, true; }  // top
        if off < 4 { return 9745, true; }  // bottom
        return 10435, true;                // double
    }
    // 3. Standing signs (12 woods x 32 states = 384 states) -> *_standing_sign
    if canonical >= 6923 && canonical <= 7242 {
        let idx = (canonical - 6923) / 32;
        let rot = ((canonical - 6923) % 32) >> 1;
        return BR_STANDING_SIGN_BASES[idx] + rot, true;
    }
    if canonical >= 24999 && canonical <= 25030 { return 20967 + ((canonical - 24999) >> 1), true; } // crimson_standing_sign
    if canonical >= 25031 && canonical <= 25062 { return 20691 + ((canonical - 25031) >> 1), true; } // warped_standing_sign
    // 4. dark_oak_wall_sign (7463..7470) -> darkoak_wall_sign (13341..13346)
    if canonical >= 7463 && canonical <= 7470 { return 13343 + ((canonical - 7463) >> 1), true; }
    // 5. All 13 wall_hanging_signs (8335..8438) -> *_hanging_sign (attached=0, hanging=0, facing=2..5)
    if canonical >= 8335 && canonical <= 8438 {
        let idx = (canonical - 8335) / 8;
        let dir = ((canonical - 8335) % 8) >> 1;
        return BR_HANGING_SIGN_BASES[idx] + 2 + dir, true;
    }
    // 6. Cauldrons (water, lava, powder_snow) -> minecraft:cauldron
    if canonical >= 11195 && canonical <= 11197 { return 21770 + ((canonical - 11195) as u32) * 2, true; }
    if canonical == 11198 { return 21781, true; }
    if canonical >= 11199 && canonical <= 11201 { return 21784 + ((canonical - 11199) as u32) * 2, true; }
    // 7. Light (14382..14413) -> light_block_0..15
    if canonical >= 14382 && canonical <= 14413 {
        return BR_LIGHT_RIDS[(canonical - 14382) >> 1], true;
    }
    // 8. Wall heads & skulls (7 blocks x 8 states = 56 states)
    if canonical >= 12714 && canonical <= 12721 { return 13476 + ((canonical - 12714) >> 1), true; } // skeleton_skull
    if canonical >= 12754 && canonical <= 12761 { return 20747 + ((canonical - 12754) >> 1), true; } // wither_skeleton_skull
    if canonical >= 12794 && canonical <= 12801 { return 35 + ((canonical - 12794) >> 1), true; }    // zombie_head
    if canonical >= 12834 && canonical <= 12841 { return 7298 + ((canonical - 12834) >> 1), true; }  // player_head
    if canonical >= 12874 && canonical <= 12881 { return 15430 + ((canonical - 12874) >> 1), true; } // creeper_head
    if canonical >= 12914 && canonical <= 12921 { return 15486 + ((canonical - 12914) >> 1), true; } // dragon_head
    if canonical >= 12954 && canonical <= 12961 { return 19918 + ((canonical - 12954) >> 1), true; } // piglin_head
    // 9. Remaining renamed / multi-block Bedrock equivalents
    if canonical >= 631 && canonical <= 658 {
        let persistent_bit: u32 = if (((canonical - 631) % 4) < 2) { 2 } else { 0 };
        return 18264 + persistent_bit, true; // flowering_azalea_leaves -> azalea_leaves_flowered (bit 1 = persistent_bit)
    }
    if canonical == 2371 { return 1625, true; } // tall_seagrass[half=upper] -> seagrass[double_top]
    if canonical == 2372 { return 1626, true; } // tall_seagrass[half=lower] -> seagrass[double_bot]
    if canonical >= 8682 && canonical <= 8685 {
        let map_ct: u32[4] = [9849, 9848, 9847, 9846]; // copper_wall_torch N/S/W/E -> S/N/E/W
        return map_ct[canonical - 8682], true;
    }
    if canonical >= 10068 && canonical <= 10071 { return 18239 + ((canonical - 10068) as u32) * 8, true; } // attached_pumpkin_stem
    if canonical >= 10072 && canonical <= 10075 { return 12486 + ((canonical - 10072) as u32) * 8, true; } // attached_melon_stem
    if canonical >= 16792 && canonical <= 16795 {
        let br_beet: u32[4] = [13262, 13264, 13266, 13269];
        return br_beet[canonical - 16792], true; // beetroots -> beetroot
    }
    if canonical >= 16845 && canonical <= 16850 { return 7059, true; }  // shulker_box -> undyed_shulker_box
    if canonical == 18445 { return 13538, true; }                       // kelp_plant -> kelp
    if canonical == 24360 { return 14032, true; }                       // weeping_vines_plant -> weeping_vines
    if canonical == 24387 { return 14745, true; }                       // twisting_vines_plant -> twisting_vines
    if canonical == 33658 { return 16330, true; }                       // cave_vines_plant[berries=true]
    if canonical == 33659 { return 12015, true; }                       // cave_vines_plant[berries=false]
    if canonical >= 33745 && canonical <= 33752 {
        let stem_dir: u32[4] = [16425, 16409, 16417, 16433]; // N, S, W, E
        return stem_dir[(canonical - 33745) >> 1], true; // big_dripleaf_stem -> big_dripleaf[head=0]
    }
    if canonical >= 33753 && canonical <= 33768 {
        let off = canonical - 33753;
        let sd_dir: u32[4] = [10308, 10304, 10306, 10310]; // N, S, W, E
        let upper:  u32    = if (off % 4) < 2 { 1 } else { 0 };
        return sd_dir[off / 4] + upper, true; // small_dripleaf -> small_dripleaf_block
    }
    if canonical == 33771 { return 13453, true; } // rooted_dirt -> dirt_with_roots
    if canonical == 35441 { return 10617, true; } // frogspawn -> frog_spawn
    return 0, false;
}

fn bedrock_to_canonical_renamed(runtime_id: u32) -> u16, bool {
    if runtime_id >= 7090 && runtime_id <= 7129 { return map_bedrock_stairs_to_java(runtime_id - 7090, 7335), true; }
    if runtime_id >= 1399 && runtime_id <= 1438 { return map_bedrock_stairs_to_java(runtime_id - 1399, 14561), true; }
    if runtime_id >= 18372 && runtime_id <= 18411 { return map_bedrock_stairs_to_java(runtime_id - 18372, 19053), true; }
    if runtime_id == 9745 { return 15252, true; }  // normal_stone_slab[bottom] -> stone_slab[bottom,waterlogged=false]
    if runtime_id == 9746 { return 15250, true; }  // normal_stone_slab[top] -> stone_slab[top,waterlogged=false]
    if runtime_id == 10435 || runtime_id == 10436 { return 15254, true; } // normal_stone_double_slab -> stone_slab[double]
    if runtime_id == 13453 { return 33771, true; } // dirt_with_roots -> rooted_dirt
    if runtime_id == 10617 { return 35441, true; } // frog_spawn -> frogspawn
    if runtime_id == 7059 { return 16849, true; }  // undyed_shulker_box -> shulker_box[facing=up]
    if runtime_id >= 18264 && runtime_id <= 18267 {
        return if (runtime_id & 2) != 0 { 632 } else { 634 }, true; // azalea_leaves_flowered (bit 1 = persistent_bit, waterlogged=false)
    }
    // Standing signs (oak + 10 overworld/bamboo + crimson/warped) -> waterlogged=false
    if runtime_id >= 14655 && runtime_id <= 14670 {
        return (6892 + (runtime_id - 14655) * 2) as u16, true; // standing_sign -> oak_sign
    }
    for idx in 10 {
        let base = BR_STANDING_SIGN_BASES[idx];
        if runtime_id >= base && runtime_id < base + 16 {
            return (6924 + (idx as u32) * 32 + (runtime_id - base) * 2) as u16, true;
        }
    }
    if runtime_id >= 20967 && runtime_id <= 20982 {
        return (25000 + (runtime_id - 20967) * 2) as u16, true; // crimson_standing_sign
    }
    if runtime_id >= 20691 && runtime_id <= 20706 {
        return (25032 + (runtime_id - 20691) * 2) as u16, true; // warped_standing_sign
    }
    // darkoak_wall_sign (13341..13346) -> dark_oak_wall_sign (waterlogged=false)
    if runtime_id >= 13341 && runtime_id <= 13346 {
        let dir: u32 = if runtime_id >= 13343 { runtime_id - 13343 } else { 0 };
        return (7464 + dir * 2) as u16, true;
    }
    // All 13 wall_hanging_signs (facing=2..5) -> waterlogged=false
    for idx in 13 {
        let base = BR_HANGING_SIGN_BASES[idx];
        if runtime_id >= base + 2 && runtime_id <= base + 5 {
            return (8336 + (idx as u32) * 8 + (runtime_id - (base + 2)) * 2) as u16, true;
        }
    }
    // Cauldrons (21768..21788: water 0..6, lava 0..6, powder_snow 0..6)
    if runtime_id == 21768 || runtime_id == 21775 || runtime_id == 21782 { return 11194, true; }
    if runtime_id >= 21769 && runtime_id <= 21774 {
        return (11195 + (runtime_id - 21769) / 2) as u16, true; // water_cauldron[level=1..3]
    }
    if runtime_id >= 21776 && runtime_id <= 21781 { return 11198, true; } // lava_cauldron
    if runtime_id >= 21783 && runtime_id <= 21788 {
        return (11199 + (runtime_id - 21783) / 2) as u16, true; // powder_snow_cauldron[level=1..3]
    }
    // Wall heads & skulls (7 blocks, facing N/S/W/E) -> powered=false
    if runtime_id >= 13476 && runtime_id <= 13479 { return (12715 + (runtime_id - 13476) * 2) as u16, true; }
    if runtime_id >= 20747 && runtime_id <= 20750 { return (12755 + (runtime_id - 20747) * 2) as u16, true; }
    if runtime_id >= 35 && runtime_id <= 38 { return (12795 + (runtime_id - 35) * 2) as u16, true; }
    if runtime_id >= 7298 && runtime_id <= 7301 { return (12835 + (runtime_id - 7298) * 2) as u16, true; }
    if runtime_id >= 15430 && runtime_id <= 15433 { return (12875 + (runtime_id - 15430) * 2) as u16, true; }
    if runtime_id >= 15486 && runtime_id <= 15489 { return (12915 + (runtime_id - 15486) * 2) as u16, true; }
    if runtime_id >= 19918 && runtime_id <= 19921 { return (12955 + (runtime_id - 19918) * 2) as u16, true; }
    // beetroot (growth 0..7) -> beetroots (age 0..3)
    if runtime_id >= 13262 && runtime_id <= 13269 {
        let j_beet: u16[8] = [16792, 16792, 16793, 16793, 16794, 16794, 16794, 16795];
        return j_beet[runtime_id - 13262], true;
    }
    // small_dripleaf_block (10304..10311) -> small_dripleaf (waterlogged=false)
    if runtime_id >= 10304 && runtime_id <= 10311 {
        let j_sd: u16[8] = [33760, 33758, 33764, 33762, 33756, 33754, 33768, 33766];
        return j_sd[runtime_id - 10304], true;
    }
    if runtime_id == 1625 { return 2371, true; }
    if runtime_id == 1626 { return 2372, true; }
    if runtime_id >= 3263 && runtime_id <= 3272 {
        return (14383 + (3272 - runtime_id) * 2) as u16, true; // light_block_0..9
    }
    for lvl in 10..16 {
        if runtime_id == BR_LIGHT_RIDS[lvl] {
            return (14383 + lvl * 2) as u16, true; // light_block_10..15
        }
    }
    return 0, false;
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
    let renamed_rid, ok_ren = canonical_to_bedrock_renamed(canonical);
    if ok_ren { return renamed_rid; }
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
    let renamed_java, ok_ren = bedrock_to_canonical_renamed(runtime_id);
    if ok_ren { return renamed_java; }
    if is_bedrock_door_right_hinge(runtime_id) {
        return c_bedrock_rid_to_java(runtime_id - 16) + 4;
    }
    return c_bedrock_rid_to_java(runtime_id);
}

fn bedrock_is_waterlogged(canonical: u16) -> bool {
    if canonical == blocks::AIR || canonical >= blocks::state_count() {
        return false;
    }
    return c_java_is_waterlogged(canonical);
}

fn bedrock_blocks_light(runtime_id: u32) -> bool {
    return c_bedrock_blocks_light(runtime_id);
}

fn java_biome_to_bedrock(java_biome: u8) -> u32 {
    return c_java_biome_to_bedrock(java_biome);
}

fn java_item_to_bedrock(java_item_id: u16) -> i32 {
    // Disambiguate duplicate C-LUT item RIDs against official Bedrock 2225 item_registry:
    if java_item_id == 410 { return 78; }   // minecraft:snow -> minecraft:snow_layer (78)
    if java_item_id == 412 { return 80; }   // minecraft:snow_block -> minecraft:snow (80)
    if java_item_id == 498 { return 112; }  // minecraft:nether_bricks -> minecraft:nether_brick block (112)
    if java_item_id == 1396 { return 533; } // minecraft:nether_brick -> minecraft:netherbrick item (533)
    // Exact Bedrock 2225 item RIDs for renamed Java 26.3 items missing in C LUT:
    if java_item_id == 58 { return -318; }  // rooted_dirt -> dirt_with_roots
    if java_item_id == 228 { return -325; } // flowering_azalea_leaves -> azalea_leaves_flowered
    if java_item_id == 339 { return -336; } // small_dripleaf -> small_dripleaf_block
    if java_item_id == 355 { return -899; } // stone_slab -> normal_stone_slab
    if java_item_id == 409 { return 67; }   // cobblestone_stairs -> stone_stairs
    if java_item_id == 578 { return -943; } // light -> light_block_15
    if java_item_id == 641 { return -4; }   // prismarine_brick_stairs -> prismarine_bricks_stairs
    if java_item_id == 681 { return 228; }  // light_gray_glazed_terracotta -> silver_glazed_terracotta
    if java_item_id == 793 { return -178; } // end_stone_brick_stairs -> end_brick_stairs
    if java_item_id == 968 { return 373; }  // furnace_minecart -> minecart (Bedrock visual fallback)
    if java_item_id >= 1219 && java_item_id <= 1234 { return 421; } // all 16 *_bed -> bed
    if java_item_id >= 1239 && java_item_id <= 1254 { return 423; } // all 16 explorer maps -> filled_map
    if java_item_id == 1363 { return 452; } // zombified_piglin_spawn_egg -> zombie_pigman_spawn_egg
    if java_item_id == 1375 { return 524; } // item_frame -> frame
    if java_item_id == 1376 { return 638; } // glow_item_frame -> glow_frame
    if java_item_id == 1382 { return 526; } // map -> empty_map
    if java_item_id >= 1417 && java_item_id <= 1432 { return 577; } // all 16 *_banner -> banner
    if java_item_id == 1443 || java_item_id == 1444 { return 303; } // spectral/tipped_arrow -> arrow
    if java_item_id == 1458 { return 390; } // knowledge_book -> book (Bedrock visual fallback)
    if java_item_id == 1459 { return 323; } // debug_stick -> stick (Bedrock visual fallback)
    if java_item_id == 1576 { return -468; } // frogspawn -> frog_spawn
    return c_java_item_to_bedrock(java_item_id);
}

fn bedrock_item_to_java(bedrock_rid: i32) -> u16 {
    if bedrock_rid == 78 { return 410; }   // snow_layer -> minecraft:snow
    if bedrock_rid == 80 { return 412; }   // snow -> minecraft:snow_block
    if bedrock_rid == 112 { return 498; }  // nether_brick (block) -> minecraft:nether_bricks
    if bedrock_rid == 533 { return 1396; } // netherbrick (item) -> minecraft:nether_brick
    if bedrock_rid == -318 { return 58; }  // dirt_with_roots -> rooted_dirt
    if bedrock_rid == -325 { return 228; } // azalea_leaves_flowered -> flowering_azalea_leaves
    if bedrock_rid == -336 { return 339; } // small_dripleaf_block -> small_dripleaf
    if bedrock_rid == -899 { return 355; } // normal_stone_slab -> stone_slab
    if bedrock_rid == 67 { return 409; }   // stone_stairs -> cobblestone_stairs
    if bedrock_rid == -943 { return 578; } // light_block_15 -> light
    if bedrock_rid == -4 { return 641; }   // prismarine_bricks_stairs -> prismarine_brick_stairs
    if bedrock_rid == 228 { return 681; }  // silver_glazed_terracotta -> light_gray_glazed_terracotta
    if bedrock_rid == -178 { return 793; } // end_brick_stairs -> end_stone_brick_stairs
    if bedrock_rid == 421 { return 1219; } // bed -> white_bed
    if bedrock_rid == 423 { return 1238; } // filled_map -> minecraft:filled_map
    if bedrock_rid == 452 { return 1363; } // zombie_pigman_spawn_egg -> zombified_piglin_spawn_egg
    if bedrock_rid == 524 { return 1375; } // frame -> item_frame
    if bedrock_rid == 638 { return 1376; } // glow_frame -> glow_item_frame
    if bedrock_rid == 526 { return 1382; } // empty_map -> map
    if bedrock_rid == 577 { return 1417; } // banner -> white_banner
    if bedrock_rid == -468 { return 1576; } // frog_spawn -> frogspawn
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
