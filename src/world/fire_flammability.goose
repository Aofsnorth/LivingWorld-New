// Minecraft Java 26.3 fire spread, flammability/encouragement tables, burnout (age 0..15),
// rain extinguish probability, soul fire vs normal fire, infiniburn (netherrack/magma/end bedrock),
// gamerule controls (doFireTick & fire_spread_radius_around_player), and deterministic Java LCG RNG.
//
// Public invariants:
// - Bit-exact 48-bit Java LCG (`state = (state * 0x5DEECE66D + 11) & 0xFFFFFFFFFFFF`); `java_rng_next_int` returns `0` for `bound <= 0`.
// - Fire tick delay is strictly `FIRE_TICK_BASE_DELAY (30) + [0..9]` ticks.
namespace fire;

import std;
import gameplay.blocks;

// Vanilla Java FireBlock constants.
const FIRE_MAX_AGE:               i32 = 15;
const FIRE_TICK_BASE_DELAY:       i32 = 30;
const FIRE_TICK_JITTER:           i32 = 10;
const DEFAULT_FIRE_SPREAD_RADIUS: i32 = 128;

// Java java.util.Random / Minecraft LegacyRandomSource LCG constants.
const JAVA_LCG_MULT: u64 = 0x5DEECE66D;
const JAVA_LCG_ADD:  u64 = 0xB;
const JAVA_LCG_MASK: u64 = 0xFFFFFFFFFFFF;

// Deterministic 48-bit Java LCG (bit-exact with java.util.Random / LegacyRandomSource).
struct JavaRng {
    state: u64 = 0,
}

fn java_rng_from_seed(seed: i64) -> JavaRng {
    let raw = (seed as! u64) ^ JAVA_LCG_MULT;
    return JavaRng { state: raw & JAVA_LCG_MASK };
}

fn java_rng_next(r: JavaRng&, bits: i32) -> i32 {
    r.state = (r.state * JAVA_LCG_MULT + JAVA_LCG_ADD) & JAVA_LCG_MASK;
    let shift = (48 - bits) as u64;
    return (r.state >> shift) as! i32;
}

fn java_rng_next_int(r: JavaRng&, bound: i32) -> i32 {
    if bound <= 0 { return 0; }
    if (bound & (bound - 1)) == 0 {
        let n: i64 = java_rng_next(r, 31);
        return ((bound * n) >> 31) as! i32;
    }
    var bits: i32 = 0;
    var val:  i32 = 0;
    while true {
        bits = java_rng_next(r, 31);
        val = bits % bound;
        if bits - val + (bound - 1) >= 0 {
            return val;
        }
    }
    return 0;
}

fn java_rng_next_float(r: JavaRng&) -> f32 {
    let n: f32 = java_rng_next(r, 24);
    return n / 16777216.0;
}

fn java_rng_next_bool(r: JavaRng&) -> bool {
    return java_rng_next(r, 1) != 0;
}

// Vanilla FireBlock.getFireTickDelay(random): 30 + random.nextInt(10).
fn next_fire_tick_delay(r: JavaRng&) -> i32 {
    return FIRE_TICK_BASE_DELAY + java_rng_next_int(r, FIRE_TICK_JITTER);
}

// Vanilla encouragement (ignite_odds / spread chance) and flammability (burn_odds / destroy chance).
struct Flammability {
    encouragement: i32 = 0,
    flammability:  i32 = 0,
}

struct PlayerPos {
    dim: i32 = 0,
    x:   i32 = 0,
    y:   i32 = 0,
    z:   i32 = 0,
}

struct FireRules {
    do_fire_tick:                     bool = true,
    fire_spread_radius_around_player: i32  = DEFAULT_FIRE_SPREAD_RADIUS,
}

struct IgnitedTnt {
    dim: i32 = 0,
    x:   i32 = 0,
    y:   i32 = 0,
    z:   i32 = 0,
}

struct FireTickResult {
    extinguished:     bool = false,
    age_changed:      bool = false,
    new_age:          i32  = 0,
    blocks_burned:    i32  = 0,
    fires_spread:     i32  = 0,
    tnt_ignited:      i32  = 0,
    next_delay_ticks: i32  = 0,
    skipped_by_rule:  bool = false,
}

// String helpers (zero allocations).
fn str_starts_with(hay: const u8[:], pre: const u8[:]) -> bool {
    if pre.len == 0 || hay.len < pre.len { return false; }
    return hay[0..pre.len] == pre;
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

fn is_nether_wood_name(name: const u8[:]) -> bool {
    return str_has_sub(name, "crimson_") || str_has_sub(name, "warped_");
}

fn is_overworld_wood_prefix(name: const u8[:]) -> bool {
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
        || str_starts_with(name, "minecraft:poplar_");
}

// Exact Minecraft Java 26.3 FireBlock.bootStrap() encouragement (igniteOdds) & flammability (burnOdds).
fn flammability_by_name(name: const u8[:]) -> Flammability {
    if name.len == 0 || is_nether_wood_name(name) {
        return Flammability {};
    }

    // Planks, bamboo_mosaic, wooden slabs, wooden stairs, wooden fences, wooden fence gates: (5, 20).
    if str_ends_with(name, "_planks") || name == "minecraft:bamboo_mosaic" {
        return Flammability { encouragement: 5, flammability: 20 };
    }
    if is_overworld_wood_prefix(name) {
        if str_ends_with(name, "_slab")
            || str_ends_with(name, "_stairs")
            || str_ends_with(name, "_fence")
            || str_ends_with(name, "_fence_gate") {
            return Flammability { encouragement: 5, flammability: 20 };
        }
        if str_ends_with(name, "_shelf") {
            return Flammability { encouragement: 30, flammability: 20 };
        }
    }

    // Logs, wood, stripped logs/wood, bamboo block: (5, 5).
    if str_ends_with(name, "_log")
        || str_ends_with(name, "_wood")
        || name == "minecraft:bamboo_block"
        || name == "minecraft:stripped_bamboo_block" {
        return Flammability { encouragement: 5, flammability: 5 };
    }

    // Leaves: (30, 60).
    if str_ends_with(name, "_leaves") {
        return Flammability { encouragement: 30, flammability: 60 };
    }

    // Wool (and 26.3 wool slabs/stairs/cushions): (30, 60).
    if str_ends_with(name, "_wool")
        || str_ends_with(name, "_wool_slab")
        || str_ends_with(name, "_wool_stairs")
        || str_ends_with(name, "_cushion") {
        return Flammability { encouragement: 30, flammability: 60 };
    }

    // Moss carpets & moss blocks: (60, 100); wool carpets: (60, 20).
    if name == "minecraft:moss_carpet"
        || name == "minecraft:moss_block"
        || name == "minecraft:pale_moss_carpet"
        || name == "minecraft:pale_moss_block"
        || name == "minecraft:pale_hanging_moss" {
        return Flammability { encouragement: 60, flammability: 100 };
    }
    if str_ends_with(name, "_carpet") {
        return Flammability { encouragement: 60, flammability: 20 };
    }

    // Exact individual vanilla FireBlock.bootStrap() registrations.
    if name == "minecraft:tnt" || name == "minecraft:vine" || name == "minecraft:glow_lichen" {
        return Flammability { encouragement: 15, flammability: 100 };
    }
    if name == "minecraft:bookshelf"
        || name == "minecraft:lectern"
        || name == "minecraft:bee_nest" {
        return Flammability { encouragement: 30, flammability: 20 };
    }
    if name == "minecraft:beehive"
        || name == "minecraft:composter"
        || name == "minecraft:mangrove_roots" {
        return Flammability { encouragement: 5, flammability: 20 };
    }
    if name == "minecraft:hay_block" || name == "minecraft:straw_bed" {
        return Flammability { encouragement: 60, flammability: 20 };
    }
    if name == "minecraft:coal_block" {
        return Flammability { encouragement: 5, flammability: 5 };
    }
    if name == "minecraft:dried_kelp_block" {
        return Flammability { encouragement: 30, flammability: 60 };
    }
    if name == "minecraft:target" {
        return Flammability { encouragement: 15, flammability: 20 };
    }
    if name == "minecraft:scaffolding"
        || name == "minecraft:bamboo"
        || name == "minecraft:bamboo_sapling" {
        return Flammability { encouragement: 60, flammability: 60 };
    }

    // Flammable flora, grasses, ferns, bushes, flowers, dripleaves, leaf litter: (60, 100).
    if name == "minecraft:short_grass"
        || name == "minecraft:tall_grass"
        || name == "minecraft:fern"
        || name == "minecraft:large_fern"
        || name == "minecraft:dead_bush"
        || name == "minecraft:bush"
        || name == "minecraft:short_dry_grass"
        || name == "minecraft:tall_dry_grass"
        || name == "minecraft:firefly_bush"
        || name == "minecraft:leaf_litter"
        || name == "minecraft:red_shrub"
        || name == "minecraft:sweet_berry_bush"
        || name == "minecraft:azalea"
        || name == "minecraft:flowering_azalea"
        || name == "minecraft:hanging_roots"
        || name == "minecraft:spore_blossom"
        || name == "minecraft:big_dripleaf"
        || name == "minecraft:big_dripleaf_stem"
        || name == "minecraft:small_dripleaf"
        || name == "minecraft:pink_petals"
        || name == "minecraft:wildflowers"
        || name == "minecraft:cactus_flower"
        || name == "minecraft:dandelion"
        || name == "minecraft:poppy"
        || name == "minecraft:blue_orchid"
        || name == "minecraft:allium"
        || name == "minecraft:azure_bluet"
        || name == "minecraft:red_tulip"
        || name == "minecraft:orange_tulip"
        || name == "minecraft:white_tulip"
        || name == "minecraft:pink_tulip"
        || name == "minecraft:oxeye_daisy"
        || name == "minecraft:cornflower"
        || name == "minecraft:lily_of_the_valley"
        || name == "minecraft:wither_rose"
        || name == "minecraft:closed_eyeblossom"
        || name == "minecraft:open_eyeblossom"
        || name == "minecraft:sunflower"
        || name == "minecraft:lilac"
        || name == "minecraft:rose_bush"
        || name == "minecraft:peony"
        || name == "minecraft:torchflower"
        || name == "minecraft:pitcher_plant" {
        return Flammability { encouragement: 60, flammability: 100 };
    }

    return Flammability {};
}

fn flammability_of(block_id: u16) -> Flammability {
    if blocks::is_air_like(block_id) || blocks::is_waterlogged(block_id) {
        return Flammability {};
    }
    var name: u8[>..] = [];
    blocks::append_name(block_id, name);
    return flammability_by_name(name);
}

fn encouragement_of(block_id: u16) -> i32 {
    return flammability_of(block_id).encouragement;
}

fn burn_odds_of(block_id: u16) -> i32 {
    return flammability_of(block_id).flammability;
}

fn is_flammable(block_id: u16) -> bool {
    return encouragement_of(block_id) > 0;
}

// Fire block classification helpers (zero hardcoded raw block IDs).
fn is_normal_fire(block_id: u16) -> bool {
    if blocks::is_air_like(block_id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(block_id, name);
    return name == "minecraft:fire";
}

fn is_soul_fire(block_id: u16) -> bool {
    if blocks::is_air_like(block_id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(block_id, name);
    return name == "minecraft:soul_fire";
}

fn is_any_fire(block_id: u16) -> bool {
    if blocks::is_air_like(block_id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(block_id, name);
    return name == "minecraft:fire" || name == "minecraft:soul_fire";
}

// Match any TNT block state (unstable=false or unstable=true).
fn is_tnt_block(block_id: u16) -> bool {
    if block_id == blocks::TNT { return true; }
    if blocks::is_air_like(block_id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(block_id, name);
    return name == "minecraft:tnt";
}

// Infiniburn tags per dimension: netherrack & magma_block everywhere, plus bedrock in The End.
