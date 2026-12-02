// Canonical Minecraft 26.3 biome IDs, sea/lava constants, and structure locator metadata.
//
// Public invariants:
// - Canonical Java 26.3 biome IDs form a dense `0..BIOME_COUNT - 1` (`0..66`, `67` biomes) registry order.
// - Global height constants: `SEA_LEVEL = 63`, `LAVA_LEVEL = -54`, `SUPERFLAT_GROUND_Y = -61`, `SUPERFLAT_SPAWN_Y = -60`.
namespace terrain;

const SEA_LEVEL:          i32 = 63;
const LAVA_LEVEL:         i32 = -54;
const SUPERFLAT_GROUND_Y: i32 = -61;
const SUPERFLAT_SPAWN_Y:  i32 = -60;

// Canonical biome IDs matching Minecraft 26.3 registry order (67 biomes, 0..66)
const BIOME_COUNT:                    i32 = 67;
const BIOME_BADLANDS:                 u8  = 0;
const BIOME_BAMBOO_JUNGLE:            u8  = 1;
const BIOME_BASALT_DELTAS:            u8  = 2;
const BIOME_BEACH:                    u8  = 3;
const BIOME_BIRCH_FOREST:             u8  = 4;
const BIOME_CHERRY_GROVE:             u8  = 5;
const BIOME_COLD_OCEAN:               u8  = 6;
const BIOME_CRIMSON_FOREST:           u8  = 7;
const BIOME_DAPPLED_FOREST:           u8  = 8;
const BIOME_DARK_FOREST:              u8  = 9;
const BIOME_DEEP_COLD_OCEAN:          u8  = 10;
const BIOME_DEEP_DARK:                u8  = 11;
const BIOME_DEEP_FROZEN_OCEAN:        u8  = 12;
const BIOME_DEEP_LUKEWARM_OCEAN:      u8  = 13;
const BIOME_DEEP_OCEAN:               u8  = 14;
const BIOME_DESERT:                   u8  = 15;
const BIOME_DRIPSTONE_CAVES:          u8  = 16;
const BIOME_END_BARRENS:              u8  = 17;
const BIOME_END_HIGHLANDS:            u8  = 18;
const BIOME_END_MIDLANDS:             u8  = 19;
const BIOME_ERODED_BADLANDS:          u8  = 20;
const BIOME_FLOWER_FOREST:            u8  = 21;
const BIOME_FOREST:                   u8  = 22;
const BIOME_FROZEN_OCEAN:             u8  = 23;
const BIOME_FROZEN_PEAKS:             u8  = 24;
const BIOME_FROZEN_RIVER:             u8  = 25;
const BIOME_GROVE:                    u8  = 26;
const BIOME_ICE_SPIKES:               u8  = 27;
const BIOME_JAGGED_PEAKS:             u8  = 28;
const BIOME_JUNGLE:                   u8  = 29;
const BIOME_LUKEWARM_OCEAN:           u8  = 30;
const BIOME_LUSH_CAVES:               u8  = 31;
const BIOME_MANGROVE_SWAMP:           u8  = 32;
const BIOME_MEADOW:                   u8  = 33;
const BIOME_MUSHROOM_FIELDS:          u8  = 34;
const BIOME_NETHER_WASTES:            u8  = 35;
const BIOME_OCEAN:                    u8  = 36;
const BIOME_OLD_GROWTH_BIRCH_FOREST:  u8  = 37;
const BIOME_OLD_GROWTH_PINE_TAIGA:    u8  = 38;
const BIOME_OLD_GROWTH_SPRUCE_TAIGA:  u8  = 39;
const BIOME_PALE_GARDEN:              u8  = 40;
const BIOME_PLAINS:                   u8  = 41;
const BIOME_RIVER:                    u8  = 42;
const BIOME_SAVANNA:                  u8  = 43;
const BIOME_SAVANNA_PLATEAU:          u8  = 44;
const BIOME_SMALL_END_ISLANDS:        u8  = 45;
const BIOME_SNOWY_BEACH:              u8  = 46;
const BIOME_SNOWY_PLAINS:             u8  = 47;
const BIOME_SNOWY_SLOPES:             u8  = 48;
const BIOME_SNOWY_TAIGA:              u8  = 49;
const BIOME_SOUL_SAND_VALLEY:         u8  = 50;
const BIOME_SPARSE_JUNGLE:            u8  = 51;
const BIOME_STONY_PEAKS:              u8  = 52;
const BIOME_STONY_SHORE:              u8  = 53;
const BIOME_SULFUR_CAVES:             u8  = 54;
const BIOME_SUNFLOWER_PLAINS:         u8  = 55;
const BIOME_SWAMP:                    u8  = 56;
const BIOME_TAIGA:                    u8  = 57;
const BIOME_THE_END:                  u8  = 58;
const BIOME_THE_VOID:                 u8  = 59;
const BIOME_WARM_OCEAN:               u8  = 60;
const BIOME_WARPED_FOREST:            u8  = 61;
const BIOME_WINDSWEPT_FOREST:         u8  = 62;
const BIOME_WINDSWEPT_GRAVELLY_HILLS: u8  = 63;
const BIOME_WINDSWEPT_HILLS:          u8  = 64;
const BIOME_WINDSWEPT_SAVANNA:        u8  = 65;
const BIOME_WOODED_BADLANDS:          u8  = 66;

// Java 26.3 "Wilderness Bound" structure locator metadata (abandoned_camp, data/minecraft/worldgen/structure_set/abandoned_camp.json)
const ABANDONED_CAMP_SPACING:    i32 = 37;
const ABANDONED_CAMP_SEPARATION: i32 = 8;
const ABANDONED_CAMP_SALT:       u64 = 91231127;

struct StructureLocation {
    found:   bool = false,
    chunk_x: i32  = 0,
    chunk_z: i32  = 0,
    block_x: i32  = 0,
    block_z: i32  = 0,
    biome:   u8   = BIOME_PLAINS,
}

// Upstream SteelMC 0.16.0+mc26.3 (`steel_bridge.dll`) exposes only Overworld chunk generation.
fn has_native_nether_end() -> bool {
    return false;
}
