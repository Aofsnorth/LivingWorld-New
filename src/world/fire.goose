// Minecraft Java 26.3 fire spread, flammability/encouragement tables, burnout (age 0..15),
// rain extinguish probability, soul fire vs normal fire, infiniburn (netherrack/magma/end bedrock),
// gamerule controls (doFireTick & fire_spread_radius_around_player), and deterministic Java LCG RNG.
namespace fire;

import std;
import gameplay.blocks;
import world.chunk;
import world.weather;
import world.world;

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

    // Planks, wooden slabs, wooden stairs, wooden fences, wooden fence gates: (5, 20).
    if str_ends_with(name, "_planks") {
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

// Infiniburn tags per dimension: netherrack & magma_block everywhere, plus bedrock in The End.
fn is_infiniburn_block(dim: i32, block_id: u16) -> bool {
    if block_id == blocks::NETHERRACK || block_id == blocks::MAGMA_BLOCK {
        return true;
    }
    if dim == world::DIM_END && block_id == blocks::BEDROCK {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(block_id, name);
    if name == "minecraft:netherrack" || name == "minecraft:magma_block" {
        return true;
    }
    return dim == world::DIM_END && name == "minecraft:bedrock";
}

// Vanilla #soul_fire_base_blocks tag: soul_sand and soul_soil.
fn is_soul_fire_base(block_id: u16) -> bool {
    if block_id == blocks::SOUL_SAND { return true; }
    var name: u8[>..] = [];
    blocks::append_name(block_id, name);
    return name == "minecraft:soul_sand" || name == "minecraft:soul_soil";
}

// Extract age (0..15) from a minecraft:fire state ID. Returns -1 if not normal fire.
fn fire_age(block_id: u16) -> i32 {
    if !is_normal_fire(block_id) { return -1; }
    var st: u8[>..] = [];
    blocks::append_canonical_state(block_id, st);
    // Canonical state contains "age=<num>"
    var i: i64 = 0;
    while i + 4 < st.len {
        if st[i..i + 4] == "age=" {
            var pos = i + 4;
            var val: i32 = 0;
            var any = false;
            while pos < st.len && st[pos] >= 48 && st[pos] <= 57 {
                val = val * 10 + (st[pos] - 48);
                any = true;
                pos++;
            }
            if any { return val; }
            return 0;
        }
        i++;
    }
    return 0;
}

fn clamp_age(age: i32) -> i32 {
    if age < 0 { return 0; }
    if age > FIRE_MAX_AGE { return FIRE_MAX_AGE; }
    return age;
}

// Resolve canonical minecraft:fire state ID for explicit age and directional faces.
fn fire_state_id(age: i32, east: bool, north: bool, south: bool, up: bool, west: bool) -> u16 {
    let a = clamp_age(age);
    var s: u8[>..] = [];
    format(
        s,
        "minecraft:fire[age=",
        a,
        ",east=",
        if east { "true" } else { "false" },
        ",north=",
        if north { "true" } else { "false" },
        ",south=",
        if south { "true" } else { "false" },
        ",up=",
        if up { "true" } else { "false" },
        ",west=",
        if west { "true" } else { "false" },
        "]",
    );
    let sid = blocks::id_by_state_str(s);
    if sid >= 0 { return sid as u16; }
    return blocks::id_by_name("minecraft:fire");
}

fn soul_fire_state_id() -> u16 {
    return blocks::id_by_name("minecraft:soul_fire");
}

// Vanilla FireBlock.getStateWithAge: floor fire clears side faces; otherwise attaches to flammable faces.
fn fire_state_for_pos(w: world::World&, dim: i32, x: i32, y: i32, z: i32, age: i32) -> u16 {
    let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    if bok && (blocks::is_solid(below) || is_flammable(below)) {
        if blocks::is_solid(below) {
            return fire_state_id(age, false, false, false, false, false);
        }
    }
    let e_blk, e_ok = world::get_block_if_loaded_dim(w, dim, x + 1, y, z);
    let n_blk, n_ok = world::get_block_if_loaded_dim(w, dim, x, y, z - 1);
    let s_blk, s_ok = world::get_block_if_loaded_dim(w, dim, x, y, z + 1);
    let u_blk, u_ok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    let w_blk, w_ok = world::get_block_if_loaded_dim(w, dim, x - 1, y, z);
    let east = e_ok && is_flammable(e_blk);
    let north = n_ok && is_flammable(n_blk);
    let south = s_ok && is_flammable(s_blk);
    let up = u_ok && is_flammable(u_blk);
    let west = w_ok && is_flammable(w_blk);
    return fire_state_id(age, east, north, south, up, west);
}

// Resolve normal fire vs soul fire when igniting at (x, y, z) based on block below.
fn resolve_ignition_state(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u16 {
    let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    if bok && is_soul_fire_base(below) {
        return soul_fire_state_id();
    }
    return fire_state_for_pos(w, dim, x, y, z, 0);
}

// Check if any of the 6 adjacent blocks is flammable.
fn has_flammable_neighbor(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    for d in 6 {
        let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx6[d], y + dy6[d], z + dz6[d]);
        if ok && is_flammable(nb) {
            return true;
        }
    }
    return false;
}

// Maximum encouragement (ignite_odds) among the 6 adjacent blocks.
fn max_neighbor_encouragement(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i32 {
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var best: i32 = 0;
    for d in 6 {
        let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx6[d], y + dy6[d], z + dz6[d]);
        if ok {
            let enc = encouragement_of(nb);
            if enc > best { best = enc; }
        }
    }
    return best;
}

// Vanilla FireBlock.canSurvive / SoulFireBlock.canSurvive.
fn can_survive_normal_fire(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    if bok && blocks::is_solid(below) {
        return true;
    }
    return has_flammable_neighbor(w, dim, x, y, z);
}

fn can_survive_soul_fire(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    return bok && is_soul_fire_base(below);
}

// Biome precipitation & humidity helpers.
fn is_dry_biome_name(bname: const u8[:]) -> bool {
    return str_has_sub(bname, "desert")
        || str_has_sub(bname, "savanna")
        || str_has_sub(bname, "badlands")
        || str_has_sub(bname, "nether")
        || str_has_sub(bname, "soul_sand_valley")
        || str_has_sub(bname, "crimson_forest")
        || str_has_sub(bname, "warped_forest")
        || str_has_sub(bname, "basalt_deltas")
        || str_has_sub(bname, "end");
}

fn is_humid_biome_name(bname: const u8[:]) -> bool {
    return str_has_sub(bname, "jungle")
        || str_has_sub(bname, "swamp")
        || str_has_sub(bname, "mushroom_fields");
}

fn is_humid_at(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cx = world::floor_div16(x);
    let cz = world::floor_div16(z);
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx < 0 { return false; }
    let biome = chunk::get_biome_3d(w.chunks[cidx], x - cx * 16, y, z - cz * 16);
    var bname: u8[>..] = [];
    blocks::append_biome_name(biome, bname);
    return is_humid_biome_name(bname);
}

fn is_raining_at(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if dim != world::DIM_OVERWORLD { return false; }
    if w.weather_state.phase == weather::Phase.Clear { return false; }
    let cx = world::floor_div16(x);
    let cz = world::floor_div16(z);
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx < 0 { return false; }
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    let mb = chunk::motion_blocking_y(w.chunks[cidx], lx, lz);
    if y <= mb { return false; }
    let biome = chunk::get_biome_3d(w.chunks[cidx], lx, y, lz);
    var bname: u8[>..] = [];
    blocks::append_biome_name(biome, bname);
    return !is_dry_biome_name(bname);
}

// Vanilla FireBlock.isNearRain: center or any of the 4 horizontal neighbors is exposed to rain.
fn is_near_rain(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return is_raining_at(w, dim, x, y, z)
        || is_raining_at(w, dim, x - 1, y, z)
        || is_raining_at(w, dim, x + 1, y, z)
        || is_raining_at(w, dim, x, y, z - 1)
        || is_raining_at(w, dim, x, y, z + 1);
}

// Vanilla rain extinguish probability: 0.2 + age * 0.03 (0.20 at age 0, 0.65 at age 15).
fn rain_extinguish_probability(age: i32) -> f32 {
    let a: f32 = clamp_age(age);
    return 0.2 + a * 0.03;
}

// Vanilla Java 26.3 gamerule gate: doFireTick + fire_spread_radius_around_player.
// radius == 0 disables fire tick; radius < 0 allows globally; radius > 0 requires a player within radius.
fn is_fire_tick_allowed(rules: FireRules, dim: i32, x: i32, y: i32, z: i32, players: const PlayerPos[:]) -> bool {
    if !rules.do_fire_tick { return false; }
    if rules.fire_spread_radius_around_player == 0 { return false; }
    if rules.fire_spread_radius_around_player < 0 { return true; }
    if players.len == 0 { return false; }
    let r = rules.fire_spread_radius_around_player as i64;
    let r2 = r * r;
    for i in players.len {
        let p = players[i];
        if p.dim != dim { continue; }
        let dx = (p.x - x) as i64;
        let dy = (p.y - y) as i64;
        let dz = (p.z - z) as i64;
        if dx * dx + dy * dy + dz * dz <= r2 {
            return true;
        }
    }
    return false;
}

// Vanilla FireBlock.checkBurnOut on a single neighbor block.
fn try_burn_neighbor(
    w:       world::World&,
    dim:     i32,
    r:       JavaRng&,
    nx:      i32,
    ny:      i32,
    nz:      i32,
    chance:  i32,
    age:     i32,
    out_tnt: IgnitedTnt[>..]&,
    res:     FireTickResult&,
) {
    let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
    if !ok { return; }
    let burn = burn_odds_of(nb);
    if burn <= 0 || chance <= 0 { return; }
    if java_rng_next_int(r, chance) < burn {
        if nb == blocks::TNT {
            world::set_block_dim(w, dim, nx, ny, nz, blocks::AIR);
            out_tnt.push(IgnitedTnt { dim: dim, x: nx, y: ny, z: nz });
            res.tnt_ignited++;
            res.blocks_burned++;
            return;
        }
        if java_rng_next_int(r, age + 10) < 5 && !is_raining_at(w, dim, nx, ny, nz) {
            let spread_age = clamp_age(age + java_rng_next_int(r, 5) / 4);
            let fstate = fire_state_for_pos(w, dim, nx, ny, nz, spread_age);
            world::set_block_dim(w, dim, nx, ny, nz, fstate);
            res.fires_spread++;
        } else {
            world::set_block_dim(w, dim, nx, ny, nz, blocks::AIR);
        }
        res.blocks_burned++;
    }
}

// Execute one full vanilla Java 26.3 FireBlock / SoulFireBlock tick at (dim, x, y, z).
fn tick_fire_block(
    w:       world::World&,
    dim:     i32,
    x:       i32,
    y:       i32,
    z:       i32,
    r:       JavaRng&,
    rules:   FireRules,
    players: const PlayerPos[:],
    out_tnt: IgnitedTnt[>..]&,
) -> FireTickResult {
    var res = FireTickResult {};
    let cur, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok { return res; }

    // Soul fire: never spreads, never ages, never extinguished by rain; only checks base block.
    if is_soul_fire(cur) {
        if !can_survive_soul_fire(w, dim, x, y, z) {
            world::set_block_dim(w, dim, x, y, z, blocks::AIR);
            res.extinguished = true;
        }
        return res;
    }

    if !is_normal_fire(cur) { return res; }

    // 1. Always schedule next tick delay (30 + nextInt(10)).
    res.next_delay_ticks = next_fire_tick_delay(r);

    // 2. Gamerule gate (doFireTick & fire_spread_radius_around_player).
    if !is_fire_tick_allowed(rules, dim, x, y, z, players) {
        res.skipped_by_rule = true;
        return res;
    }

    // 3. Survival check: solid block below or at least one flammable neighbor.
    if !can_survive_normal_fire(w, dim, x, y, z) {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        res.extinguished = true;
        return res;
    }

    let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    let infiniburn = bok && is_infiniburn_block(dim, below);
    let age = fire_age(cur);
    res.new_age = age;

    // 4. Rain extinguish check (non-infiniburn fire exposed to or adjacent to rain).
    let near_rain = is_near_rain(w, dim, x, y, z);
    if !infiniburn && near_rain && java_rng_next_float(r) < rain_extinguish_probability(age) {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        res.extinguished = true;
        return res;
    }

    // 5. Age progression: min(15, age + nextInt(3) / 2).
    let next_age = clamp_age(age + java_rng_next_int(r, 3) / 2);
    if next_age != age {
        let updated = fire_state_for_pos(w, dim, x, y, z, next_age);
        world::set_block_dim(w, dim, x, y, z, updated);
        res.age_changed = true;
        res.new_age = next_age;
    }

    // 6. Burnout check (non-infiniburn fire).
    if !infiniburn {
        if !has_flammable_neighbor(w, dim, x, y, z) {
            if !(bok && blocks::is_solid(below)) || age > 3 {
                world::set_block_dim(w, dim, x, y, z, blocks::AIR);
                res.extinguished = true;
            }
            return res;
        }
        if age == FIRE_MAX_AGE && java_rng_next_int(r, 4) == 0 && !(bok && is_flammable(below)) {
            world::set_block_dim(w, dim, x, y, z, blocks::AIR);
            res.extinguished = true;
            return res;
        }
    }

    // 7. Burn out adjacent flammable blocks (east, west, down, up, north, south).
    let humid = is_humid_at(w, dim, x, y, z);
    let k: i32 = if humid { -50 } else { 0 };
    try_burn_neighbor(w, dim, r, x + 1, y, z, 300 + k, age, out_tnt, res);
    try_burn_neighbor(w, dim, r, x - 1, y, z, 300 + k, age, out_tnt, res);
    try_burn_neighbor(w, dim, r, x, y - 1, z, 250 + k, age, out_tnt, res);
    try_burn_neighbor(w, dim, r, x, y + 1, z, 250 + k, age, out_tnt, res);
    try_burn_neighbor(w, dim, r, x, y, z - 1, 300 + k, age, out_tnt, res);
    try_burn_neighbor(w, dim, r, x, y, z + 1, 300 + k, age, out_tnt, res);

    // 8. Spread fire across 3x6x3 volume (dx in -1..1, dz in -1..1, dy in -1..4).
    let is_raining_world = dim == world::DIM_OVERWORLD && w.weather_state.phase != weather::Phase.Clear;
    var dx: i32 = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            var dy: i32 = -1;
            while dy <= 4 {
                if dx != 0 || dy != 0 || dz != 0 {
                    var threshold: i32 = 100;
                    if dy > 1 {
                        threshold += (dy - 1) * 100;
                    }
                    let nx = x + dx;
                    let ny = y + dy;
                    let nz = z + dz;
                    let target, tok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
                    if tok && blocks::is_air_like(target) {
                        let enc = max_neighbor_encouragement(w, dim, nx, ny, nz);
                        if enc > 0 {
                            var spread_chance = (enc + 40 + w.difficulty * 7) / (age + 30);
                            if humid { spread_chance /= 2; }
                            if spread_chance > 0
                                && java_rng_next_int(r, threshold) <= spread_chance
                                && (!is_raining_world || !is_near_rain(w, dim, nx, ny, nz)) {
                                let new_age = clamp_age(age + java_rng_next_int(r, 5) / 4);
                                let fstate = fire_state_for_pos(w, dim, nx, ny, nz, new_age);
                                world::set_block_dim(w, dim, nx, ny, nz, fstate);
                                res.fires_spread++;
                            }
                        }
                    }
                }
                dy++;
            }
            dz++;
        }
        dx++;
    }

    return res;
}
