// Minecraft Java 26.3 fire spread, flammability/encouragement tables, burnout (age 0..15),
// rain extinguish probability, soul fire vs normal fire, infiniburn (netherrack/magma/end bedrock),
// gamerule controls (doFireTick & fire_spread_radius_around_player), and deterministic Java LCG RNG.
//
// Public invariants:
// - Fire age is clamped to `[0..FIRE_MAX_AGE (15)]`; `fire_age` returns `-1` for any non-normal-fire state.
// - Infiniburn holds for netherrack/magma in all dimensions and bedrock in `DIM_END`; soul fire requires `#soul_fire_base_blocks`.
namespace fire;

import std;
import core.java_rng;
import gameplay.blocks;
import world.chunk;
import world.weather;
import world.world;

// Vanilla Java FireBlock constants.
import world.fire_flammability;

fn is_infiniburn_block(dim: i32, block_id: u16) -> bool {
    if blocks::is_air_like(block_id) { return false; }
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
    if blocks::is_air_like(block_id) { return false; }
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
                if val <= FIRE_MAX_AGE {
                    val = val * 10 + (st[pos] - 48);
                }
                any = true;
                pos++;
            }
            if any { return clamp_age(val); }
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

// Lazily populated 512-entry LUT for minecraft:fire[age=0..15,east,north,south,up,west]
// keyed by (clamp_age(age) << 5) | face_mask, plus cached default fire / soul_fire IDs.
var g_fire_state_lut:  u16[512] = [0; 512];
var g_fire_default_id: u16      = 0;
var g_soul_fire_id:    u16      = 0;

// Resolve canonical minecraft:fire state ID for explicit age and directional faces.
fn fire_state_id(age: i32, east: bool, north: bool, south: bool, up: bool, west: bool) -> u16 {
    let a = clamp_age(age);
    var face_mask: i32 = 0;
    if east { face_mask |= 1; }
    if north { face_mask |= 2; }
    if south { face_mask |= 4; }
    if up { face_mask |= 8; }
    if west { face_mask |= 16; }
    let idx = (a << 5) | face_mask;
    let cached = g_fire_state_lut[idx];
    if cached != 0 { return cached; }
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
    var out: u16 = 0;
    if sid >= 0 && sid <= 65535 {
        out = sid as u16;
    } else {
        if g_fire_default_id == 0 {
            g_fire_default_id = blocks::id_by_name("minecraft:fire");
        }
        out = g_fire_default_id;
    }
    g_fire_state_lut[idx] = out;
    return out;
}

fn soul_fire_state_id() -> u16 {
    if g_soul_fire_id == 0 {
        g_soul_fire_id = blocks::id_by_name("minecraft:soul_fire");
    }
    return g_soul_fire_id;
}

// Vanilla FireBlock.getStateForPlacement: floor fire clears side faces when block below is
// flammable or has a sturdy top face; otherwise attaches to adjacent flammable faces.
fn fire_state_for_pos(w: world::World&, dim: i32, x: i32, y: i32, z: i32, age: i32) -> u16 {
    let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    if bok && (is_flammable(below) || world::is_sturdy_top_support(below)) {
        return fire_state_id(age, false, false, false, false, false);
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

// Vanilla FireBlock.getStateWithAge: returns soul_fire if below is a soul fire base,
// otherwise returns normal fire with the requested age and directional attachments.
fn fire_state_with_age(w: world::World&, dim: i32, x: i32, y: i32, z: i32, age: i32) -> u16 {
    let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
    if bok && is_soul_fire_base(below) {
        return soul_fire_state_id();
    }
    return fire_state_for_pos(w, dim, x, y, z, age);
}

// Resolve normal fire vs soul fire when igniting at (x, y, z) based on block below.
fn resolve_ignition_state(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u16 {
    return fire_state_with_age(w, dim, x, y, z, 0);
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
    if bok && world::is_sturdy_top_support(below) {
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
        || str_has_sub(bname, "the_end")
        || str_has_sub(bname, "end_highlands")
        || str_has_sub(bname, "end_midlands")
        || str_has_sub(bname, "small_end_islands")
        || str_has_sub(bname, "end_barrens")
        || str_has_sub(bname, "the_void");
}

// Biomes that enable minecraft:gameplay/increased_fire_burnout in Java 26.3.
fn is_humid_biome_name(bname: const u8[:]) -> bool {
    return bname == "minecraft:jungle"
        || bname == "minecraft:bamboo_jungle"
        || str_has_sub(bname, "swamp")
        || str_has_sub(bname, "mushroom_fields")
        || str_has_sub(bname, "snowy_slopes")
        || str_has_sub(bname, "frozen_peaks")
        || str_has_sub(bname, "jagged_peaks");
}

// Snowy/frozen biomes have Precipitation.SNOW (never RAIN), so weather does not extinguish fire.
fn is_snowy_biome_name(bname: const u8[:]) -> bool {
    return str_has_sub(bname, "snowy_")
        || str_has_sub(bname, "ice_spikes")
        || str_has_sub(bname, "frozen_")
        || str_has_sub(bname, "jagged_peaks")
        || bname == "minecraft:grove";
}

fn is_humid_at(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cx = world::floor_div16(x);
    let cz = world::floor_div16(z);
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx < 0 || cidx >= w.chunks.len { return false; }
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
    if cidx < 0 || cidx >= w.chunks.len { return false; }
    let lx = x - cx * 16;
    let lz = z - cz * 16;
    let mb = chunk::motion_blocking_y(w.chunks[cidx], lx, lz);
    if y <= mb { return false; }
    let biome = chunk::get_biome_3d(w.chunks[cidx], lx, y, lz);
    var bname: u8[>..] = [];
    blocks::append_biome_name(biome, bname);
    return !is_dry_biome_name(bname) && !is_snowy_biome_name(bname);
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
        let dx = (p.x as i64) - x;
        let dy = (p.y as i64) - y;
        let dz = (p.z as i64) - z;
        if dx > r || dx < -r || dy > r || dy < -r || dz > r || dz < -r { continue; }
        if dz * dz <= r2 - dx * dx - dy * dy {
            return true;
        }
    }
    return false;
}

// Vanilla FireBlock.checkBurnOut on a single neighbor block.
fn try_burn_neighbor(
    w:       world::World&,
    dim:     i32,
    r:       java_rng::JavaRng&,
    nx:      i32,
    ny:      i32,
    nz:      i32,
    chance:  i32,
    age:     i32,
    out_tnt: IgnitedTnt[>..]&,
    res:     FireTickResult&,
) {
    let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
    if !ok || chance <= 0 { return; }
    // Vanilla FireBlock.checkBurnOut always consumes `random.nextInt(chance)` even when burn_odds == 0.
    let safe_age = clamp_age(age);
    let burn = burn_odds_of(nb);
    if java_rng_next_int(r, chance) < burn {
        let tnt = is_tnt_block(nb);
        if java_rng_next_int(r, safe_age + 10) < 5 && !is_raining_at(w, dim, nx, ny, nz) {
            let spread_age = clamp_age(safe_age + java_rng_next_int(r, 5) / 4);
            let fstate = fire_state_with_age(w, dim, nx, ny, nz, spread_age);
            world::set_block_dim(w, dim, nx, ny, nz, fstate);
            res.fires_spread++;
        } else {
            world::set_block_dim(w, dim, nx, ny, nz, blocks::AIR);
        }
        if tnt {
            out_tnt.push(IgnitedTnt { dim: dim, x: nx, y: ny, z: nz });
            res.tnt_ignited++;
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
    r:       java_rng::JavaRng&,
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
    if !infiniburn && is_near_rain(w, dim, x, y, z) && java_rng_next_float(r) < rain_extinguish_probability(age) {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        res.extinguished = true;
        return res;
    }

    // 5. Age progression: min(15, age + nextInt(3) / 2), flag 4 (silent state update).
    let next_age = clamp_age(age + java_rng_next_int(r, 3) / 2);
    if next_age != age {
        let updated = fire_state_for_pos(w, dim, x, y, z, next_age);
        let _ = world::set_block_dim_raw(w, dim, x, y, z, updated);
        res.age_changed = true;
        res.new_age = next_age;
    }

    // 6. Burnout check (non-infiniburn fire).
    if !infiniburn {
        if !has_flammable_neighbor(w, dim, x, y, z) {
            if !(bok && world::is_sturdy_top_support(below)) || age > 3 {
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
    let diff = if w.difficulty < 0 { 0 } else if w.difficulty > 3 { 3 } else { w.difficulty };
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
                            var spread_chance = (enc + 40 + diff * 7) / (age + 30);
                            if humid { spread_chance /= 2; }
                            if spread_chance > 0
                                && java_rng_next_int(r, threshold) <= spread_chance
                                && (!is_raining_world || !is_near_rain(w, dim, nx, ny, nz)) {
                                let new_age = clamp_age(age + java_rng_next_int(r, 5) / 4);
                                let fstate = fire_state_with_age(w, dim, nx, ny, nz, new_age);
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
