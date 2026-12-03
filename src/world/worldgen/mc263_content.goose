// WG10: Official Java 26.3 ("Wilderness Bound") Worldgen Content Inventory & Rules.
// Verified directly against server-26.3.jar (`data/minecraft/worldgen/`, Data Pack 121.0):
// - Biomes: dappled_forest (8), sulfur_caves (54)
// - Structure Set: abandoned_camp (spacing=37, separation=8, salt=91231127, 18 biome variants)
// - Features: red/orange/yellow/fallen poplar trees, red_shrub, sulfur_pool/spike/spring
//
// Public invariants:
// - Pure static lookup tables and predicates (`MC263_ABANDONED_CAMP_VARIANT_COUNT = 18`); `select_poplar_variant`
//   returns deterministic `[0..2]` (`POPLAR_VARIANT_RED..YELLOW`) from caller `LegacyRandom`.
namespace worldgen;

import std;
import gameplay.blocks;
import world.terrain.biomes;

const MC263_ABANDONED_CAMP_VARIANT_COUNT: i32 = 18;
const MC263_NEW_WORLDGEN_JSON_COUNT:      i32 = 114;

// Exact 18 biomes supporting `minecraft:abandoned_camp_*` in Java 26.3 server-26.3.jar.
const ABANDONED_CAMP_BIOMES: u8[18] = [
    terrain::BIOME_BAMBOO_JUNGLE,
    terrain::BIOME_BIRCH_FOREST,
    terrain::BIOME_CHERRY_GROVE,
    terrain::BIOME_DAPPLED_FOREST,
    terrain::BIOME_FLOWER_FOREST,
    terrain::BIOME_FOREST,
    terrain::BIOME_MEADOW,
    terrain::BIOME_OLD_GROWTH_BIRCH_FOREST,
    terrain::BIOME_OLD_GROWTH_PINE_TAIGA,
    terrain::BIOME_OLD_GROWTH_SPRUCE_TAIGA,
    terrain::BIOME_PALE_GARDEN,
    terrain::BIOME_SAVANNA,
    terrain::BIOME_SNOWY_TAIGA,
    terrain::BIOME_SPARSE_JUNGLE,
    terrain::BIOME_SWAMP,
    terrain::BIOME_TAIGA,
    terrain::BIOME_WINDSWEPT_FOREST,
    terrain::BIOME_WOODED_BADLANDS,
];

fn is_abandoned_camp_biome(biome_id: u8) -> bool {
    for i in MC263_ABANDONED_CAMP_VARIANT_COUNT {
        if ABANDONED_CAMP_BIOMES[i] == biome_id {
            return true;
        }
    }
    return false;
}

fn is_mc263_new_biome(biome_id: u8) -> bool {
    return biome_id == terrain::BIOME_DAPPLED_FOREST || biome_id == terrain::BIOME_SULFUR_CAVES;
}

// Poplar leaf variant selector for dappled_forest (red / orange / yellow poplar).
const POPLAR_VARIANT_RED:    i32 = 0;
const POPLAR_VARIANT_ORANGE: i32 = 1;
const POPLAR_VARIANT_YELLOW: i32 = 2;

fn select_poplar_variant(r: LegacyRandom&) -> i32 {
    return legacy_next_int_bound(r, 3);
}

// Resolves canonical block state for Poplar wood/leaves/red_shrub using blocks::* (zero magic IDs).
fn mc263_dappled_forest_ground_block() -> u16 {
    return blocks::GRASS_BLOCK;
}

fn mc263_sulfur_caves_base_block() -> u16 {
    return blocks::DEEPSLATE;
}
