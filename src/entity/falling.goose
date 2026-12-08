// Edition-agnostic FallingBlock entity store & vanilla 20Hz gravity physics
// (sand, red sand, gravel, concrete powder, anvil, dragon egg, etc.).
//
// Invariants:
// - Entity IDs wrap inside `[FALLING_EID_MIN, FALLING_EID_MAX]` (`70000..79999`), disjoint from
//   `drops` (`50000..69999`), `minecart` (`80000..89999`), and `boat` (`90000+`).
// - Entities expire after `MAX_FALLING_TICKS` (600) or below per-dimension `dim_min_y(dim)`
//   (Overworld `-64..319`, Nether `0..127`, End `0..255`).
// - Anvil impact damage is clamped to `ANVIL_MAX_DAMAGE` (40.0) and degradation probability to
//   [0, 100]%; `degrade_anvil_state` preserves block facing across anvil -> chipped -> damaged -> AIR.
namespace falling;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import world.chunk;
import world.world;
import entity.drops;

const FALLING_EID_MIN:          i64 = 70000;
const FALLING_EID_MAX:          i64 = 79999;
const FALLING_GRAVITY:          f64 = 0.04;
const FALLING_AIR_DRAG:         f64 = 0.98;
const MAX_FALLING_TICKS:        i32 = 600;
const ANVIL_DAMAGE_PER_BLOCK:   f64 = 2.0;
const ANVIL_MAX_DAMAGE:         f64 = 40.0;
const ANVIL_HELMET_DAMAGE_MULT: f64 = 0.75;

struct FallingBlock {
    id:               i64,
    dim:              i32 = world::DIM_OVERWORLD,
    block_state:      u16,
    x:                f64,
    y:                f64,
    z:                f64,
    start_y:          f64  = 0.0,
    vy:               f64  = 0.0,
    impact_damage:    f64  = 0.0,
    age_ticks:        i32  = 0,
    alive:            bool = true,
    spawned_net:      bool = false,
    despawn_notified: bool = false,
}

struct AnvilImpact {
    dim:           i32,
    x:             i32,
    y:             i32,
    z:             i32,
    fall_distance: f64,
    damage:        f64,
    degraded:      bool = false,
    destroyed:     bool = false,
}

struct PendingPop {
    dim:         i32,
    x:           i32,
    y:           i32,
    z:           i32,
    block_state: u16,
}

root struct Store {
    next_id:      i64                = FALLING_EID_MIN,
    blocks:       FallingBlock[>..<] = [],
    last_impacts: AnvilImpact[>..<]  = [],
    pending_pops: PendingPop[>..<]   = [],
}

fn dim_min_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER || dim == world::DIM_END { return 0; }
    return chunk::MIN_Y;
}

fn dim_max_y(dim: i32) -> i32 {
    if dim == world::DIM_NETHER { return 127; }
    if dim == world::DIM_END { return 255; }
    return chunk::MAX_Y;
}

fn is_id_in_use(s: Store&, id: i64) -> bool {
    for fb in s.blocks {
        if (fb.alive || (fb.spawned_net && !fb.despawn_notified)) && fb.id == id { return true; }
    }
    return false;
}

fn alloc_id(s: Store&) -> i64 {
    let span = FALLING_EID_MAX - FALLING_EID_MIN + 1;
    var tries: i64 = 0;
    while tries < span {
        if s.next_id < FALLING_EID_MIN || s.next_id > FALLING_EID_MAX {
            s.next_id = FALLING_EID_MIN;
        }
        let id = s.next_id;
        s.next_id++;
        if s.next_id > FALLING_EID_MAX {
            s.next_id = FALLING_EID_MIN;
        }
        if !is_id_in_use(s, id) {
            return id;
        }
        tries++;
    }
    let fallback = if s.next_id >= FALLING_EID_MIN && s.next_id <= FALLING_EID_MAX { s.next_id } else { FALLING_EID_MIN };
    s.next_id = if fallback >= FALLING_EID_MAX { FALLING_EID_MIN } else { fallback + 1 };
    return fallback;
}

// Module-level reusable scratch buffers for zero-allocation falling-block physics hot paths.
var g_fall_name:   u8[>..]                   = [];
var g_fall_state:  u8[>..]                   = [];
var g_fall_target: u8[>..]                   = [];
var g_fall_due:    world::ScheduledTick[>..] = [];

fn str_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var matched = true;
        for j in needle.len {
            let pos = i + j;
            if pos >= hay.len || hay[pos] != needle[j] {
                matched = false;
                break;
            }
        }
        if matched { return true; }
    }
    return false;
}

fn str_ends_with(hay: const u8[:], suf: const u8[:]) -> bool {
    if suf.len == 0 || hay.len < suf.len { return false; }
    let off = hay.len - suf.len;
    for i in suf.len {
        let pos = off + i;
        if pos < 0 || pos >= hay.len || hay[pos] != suf[i] { return false; }
    }
    return true;
}

fn is_anvil(block_state: u16) -> bool {
    if blocks::is_air_like(block_state) { return false; }
    g_fall_name.clear();
    blocks::append_name(block_state, g_fall_name);
    return g_fall_name == "minecraft:anvil" || g_fall_name == "minecraft:chipped_anvil" || g_fall_name == "minecraft:damaged_anvil";
}

// Vanilla anvil entity fall damage: min(40, ceil(fall_distance - 1.0) * 2.0) for falls > 1 block.
fn anvil_fall_damage(block_state: u16, fall_distance: f64) -> f64 {
    if !is_anvil(block_state) || !is_finite(fall_distance) || fall_distance <= 1.0 { return 0.0; }
    if fall_distance >= 21.0 { return ANVIL_MAX_DAMAGE; }
    let raw = ceil(fall_distance - 1.0) * ANVIL_DAMAGE_PER_BLOCK;
    return if raw > ANVIL_MAX_DAMAGE { ANVIL_MAX_DAMAGE } else { raw };
}

// Vanilla Java #minecraft:damages_helmet mitigation (LivingEntity.hurtServer + doHurtEquipment):
// wearing a helmet reduces falling_anvil damage by 25% (* 0.75) and deals max(1, floor(raw / 4))
// durability loss to the helmet (computed from pre-mitigation raw_damage).
fn anvil_helmet_mitigation(raw_damage: f64, has_helmet: bool) -> f64, i32 {
    if !is_finite(raw_damage) || raw_damage <= 0.0 { return 0.0, 0; }
    if !has_helmet { return raw_damage, 0; }
    let dur_raw = floor(raw_damage / 4.0);
    let dur_loss: i32 = if dur_raw < 1.0 {
        1
    } else if dur_raw > 1000.0 {
        1000
    } else {
        dur_raw as i32
    };
    return raw_damage * ANVIL_HELMET_DAMAGE_MULT, dur_loss;
}

// Vanilla anvil degradation probability percentage: 5% + ceil(fall_distance - 1.0) * 5% for falls > 1 block.
// Matches FallingBlockEntity.causeFallDamage: 0.05F + (float)i * 0.05F where i = ceil(fallDistance - 1.0).
fn anvil_degrade_chance_pct(block_state: u16, fall_distance: f64) -> i32 {
    if !is_anvil(block_state) || !is_finite(fall_distance) || fall_distance <= 1.0 { return 0; }
    if fall_distance >= 20.0 { return 100; }
    let steps = ceil(fall_distance - 1.0) as i32;
    let pct = 5 + steps * 5;
    return if pct > 100 { 100 } else { pct };
}

// Floating-point probability in [0.0, 1.0] equivalent to anvil_degrade_chance_pct / 100.0.
fn anvil_degrade_chance(block_state: u16, fall_distance: f64) -> f64 {
    return anvil_degrade_chance_pct(block_state, fall_distance) / 100.0;
}

fn is_suspicious_block(block_state: u16) -> bool {
    if blocks::is_air_like(block_state) { return false; }
    g_fall_name.clear();
    blocks::append_name(block_state, g_fall_name);
    return g_fall_name == "minecraft:suspicious_sand" || g_fall_name == "minecraft:suspicious_gravel";
}

fn is_pointed_dripstone(block_state: u16) -> bool {
    if blocks::is_air_like(block_state) { return false; }
    g_fall_name.clear();
    blocks::append_name(block_state, g_fall_name);
    return g_fall_name == "minecraft:pointed_dripstone";
}

// Vanilla detachment rules for FLAG_GRAVITY blocks:
// - scaffolding only detaches when distance=7 (ScaffoldingBlock.tick)
// - downward pointed_dripstone (stalactite) only detaches when ceiling support is lost
// - standard gravity blocks detach when the block directly below is free (FallingBlock.isFree)
fn can_gravity_detach(w: world::World&, dim: i32, x: i32, y: i32, z: i32, state: u16, max_y: i32) -> bool {
    g_fall_name.clear();
    blocks::append_name(state, g_fall_name);
    if g_fall_name == "minecraft:scaffolding" {
        g_fall_state.clear();
        blocks::append_canonical_state(state, g_fall_state);
        if !str_has_sub(g_fall_state, "distance=7") { return false; }
    } else if g_fall_name == "minecraft:pointed_dripstone" {
        g_fall_state.clear();
        blocks::append_canonical_state(state, g_fall_state);
        if str_has_sub(g_fall_state, "vertical_direction=down") {
            if y >= max_y { return true; }
            let above = world::get_block_dim(w, dim, x, y + 1, z);
            if !blocks::is_solid(above) { return true; }
            g_fall_name.clear();
            blocks::append_name(above, g_fall_name);
            if g_fall_name == "minecraft:pointed_dripstone" {
                g_fall_state.clear();
                blocks::append_canonical_state(above, g_fall_state);
                return !str_has_sub(g_fall_state, "vertical_direction=down");
            }
            return false;
        }
    }
    let below = world::get_block_dim(w, dim, x, y - 1, z);
    return can_fall_into(below);
}

// Degrades anvil by one vanilla damage tier preserving facing: anvil -> chipped -> damaged -> destroyed (AIR).
fn degrade_anvil_state(state: u16) -> u16, bool {
    g_fall_name.clear();
    g_fall_state.clear();
    g_fall_target.clear();
    blocks::append_name(state, g_fall_name);
    var next_name: const u8[:] = "";
    if g_fall_name == "minecraft:anvil" {
        next_name = "minecraft:chipped_anvil";
    } else if g_fall_name == "minecraft:chipped_anvil" {
        next_name = "minecraft:damaged_anvil";
    } else if g_fall_name == "minecraft:damaged_anvil" {
        return blocks::AIR, false;
    } else {
        return state, true;
    }
    blocks::append_canonical_state(state, g_fall_state);
    var facing: const u8[:] = "north";
    if str_has_sub(g_fall_state, "facing=south") { facing = "south"; }
    else if str_has_sub(g_fall_state, "facing=west") { facing = "west"; }
    else if str_has_sub(g_fall_state, "facing=east") { facing = "east"; }
    format(g_fall_target, next_name, "[facing=", facing, "]");
    let sid = blocks::id_by_state_str(g_fall_target);
    if sid >= 0 { return sid as u16, true; }
    return blocks::id_by_name(next_name), true;
}

// Maps any *_concrete_powder block state to its matching *_concrete block state.
fn concrete_powder_to_concrete(state: u16) -> u16, bool {
    if blocks::is_air_like(state) { return blocks::AIR, false; }
    g_fall_name.clear();
    blocks::append_name(state, g_fall_name);
    if !str_ends_with(g_fall_name, "_concrete_powder") || g_fall_name.len < 7 { return blocks::AIR, false; }
    g_fall_target.clear();
    let keep_len = g_fall_name.len - 7;
    for i in keep_len { g_fall_target.push(g_fall_name[i]); } // strip "_powder"
    let cid = blocks::id_by_name(g_fall_target);
    if cid == blocks::AIR { return blocks::AIR, false; }
    return cid, true;
}

// Vanilla ConcretePowderBlock.touchesLiquid: checks current cell and the 5 non-DOWN neighbors
// (UP, +X, -X, +Z, -Z). Intentionally excludes DOWN (dy = -1) so concrete powder above water
// falls into the water before solidifying at the water's Y level.
fn touches_water(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let dx6: i32[6] = [0, 1, -1, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 0, 0, 0, 1];
    let dz6: i32[6] = [0, 0, 0, 1, -1, 0];
    for d in 6 {
        let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx6[d], y + dy6[d], z + dz6[d]);
        if ok && (blocks::is_water(nb) || blocks::is_waterlogged(nb)) {
            return true;
        }
    }
    return false;
}

// Returns true when a solid block has a non-full top face (height < 1.0, e.g. bottom slab,
// soul sand, farmland, chests, enchanting table, partial snow, beds, carpets) that causes
// a falling block whose blockPosition lands inside that cell to shatter into an item drop.
fn is_partial_break_support(state: u16) -> bool {
    if !blocks::is_solid(state) { return false; }
    g_fall_name.clear();
    blocks::append_name(state, g_fall_name);
    if str_ends_with(g_fall_name, "_slab") {
        g_fall_state.clear();
        blocks::append_canonical_state(state, g_fall_state);
        return str_has_sub(g_fall_state, "type=bottom");
    }
    if str_ends_with(g_fall_name, "_trapdoor") {
        g_fall_state.clear();
        blocks::append_canonical_state(state, g_fall_state);
        return str_has_sub(g_fall_state, "half=bottom") && str_has_sub(g_fall_state, "open=false");
    }
    if g_fall_name == "minecraft:snow" {
        g_fall_state.clear();
        blocks::append_canonical_state(state, g_fall_state);
        return !str_has_sub(g_fall_state, "layers=8");
    }
    if str_ends_with(g_fall_name, "_bed") || str_ends_with(g_fall_name, "_carpet")
        || str_ends_with(g_fall_name, "_pressure_plate") || str_ends_with(g_fall_name, "_head")
        || str_ends_with(g_fall_name, "_skull") || str_ends_with(g_fall_name, "_amethyst_bud") {
        return true;
    }
    return g_fall_name == "minecraft:soul_sand"
        || g_fall_name == "minecraft:mud"
        || g_fall_name == "minecraft:farmland"
        || g_fall_name == "minecraft:dirt_path"
        || g_fall_name == "minecraft:chest"
        || g_fall_name == "minecraft:trapped_chest"
        || g_fall_name == "minecraft:ender_chest"
        || g_fall_name == "minecraft:enchanting_table"
        || g_fall_name == "minecraft:end_portal_frame"
        || g_fall_name == "minecraft:daylight_detector"
        || g_fall_name == "minecraft:cake"
        || g_fall_name == "minecraft:stonecutter"
        || g_fall_name == "minecraft:campfire"
        || g_fall_name == "minecraft:soul_campfire"
        || g_fall_name == "minecraft:sculk_sensor"
        || g_fall_name == "minecraft:calibrated_sculk_sensor"
        || g_fall_name == "minecraft:amethyst_cluster"
        || g_fall_name == "minecraft:conduit"
        || g_fall_name == "minecraft:lantern"
        || g_fall_name == "minecraft:soul_lantern"
        || g_fall_name == "minecraft:flower_pot"
        || g_fall_name == "minecraft:brewing_stand"
        || g_fall_name == "minecraft:lily_pad";
}

fn drain_anvil_impacts(s: Store&, out: AnvilImpact[>..]&) {
    for imp in s.last_impacts { out.push(imp); }
    s.last_impacts.clear();
}

fn is_reclaimable(fb: FallingBlock) -> bool {
    return !fb.alive && (!fb.spawned_net || fb.despawn_notified);
}

fn insert_falling(s: Store&, ent: FallingBlock) {
    for i in s.blocks.len {
        if is_reclaimable(s.blocks[i]) {
            s.blocks[i] = ent;
            return;
        }
    }
    s.blocks.push(ent);
}

fn compact_dead(s: Store&) {
    var i: i64 = 0;
    while i < s.blocks.len {
        if is_reclaimable(s.blocks[i]) {
            let last = s.blocks.len - 1;
            if i != last { s.blocks[i] = s.blocks[last]; }
            let _ = s.blocks.pop();
        } else {
            i++;
        }
    }
}

fn can_fall_into(state: u16) -> bool {
    return blocks::is_air_like(state) || blocks::is_fluid(state) || blocks::is_replaceable(state) || !blocks::is_solid(state);
}

fn can_place_landed(state: u16) -> bool {
    return blocks::is_air_like(state) || blocks::is_fluid(state) || blocks::is_replaceable(state);
}

fn spawn_dim(s: Store&, dim: i32, bx: i32, by: i32, bz: i32, block_state: u16) -> i64 {
    let id = alloc_id(s);
    insert_falling(s, FallingBlock {
        id:          id,
        dim:         dim,
        block_state: block_state,
        x:           bx + 0.5,
        y:           by,
        z:           bz + 0.5,
        start_y:     by,
    });
    return id;
}

fn spawn(s: Store&, bx: i32, by: i32, bz: i32, block_state: u16) -> i64 {
    return spawn_dim(s, world::DIM_OVERWORLD, bx, by, bz, block_state);
}

fn is_sugar_cane_state(state: u16) -> bool {
    return state >= blocks::SUGAR_CANE && state < blocks::SUGAR_CANE + 16;
}

fn is_cactus_state(state: u16) -> bool {
    return state >= blocks::CACTUS && state < blocks::CACTUS + 16;
}

// Pops any stacked sugar_cane or cactus column above a falling block when it detaches.
fn pop_column_above_on_fall(s: Store&, w: world::World&, dim: i32, x: i32, start_y: i32, z: i32) {
    let max_y = dim_max_y(dim);
    var cy = start_y;
    while cy <= max_y {
        let b, ok = world::get_block_if_loaded_dim(w, dim, x, cy, z);
        if !ok || (!is_sugar_cane_state(b) && !is_cactus_state(b)) { break; }
        world::set_block_dim(w, dim, x, cy, z, blocks::AIR);
        s.pending_pops.push(PendingPop {
            dim:         dim,
            x:           x,
            y:           cy,
            z:           z,
            block_state: b,
        });
        cy++;
    }
}

// Pops any cactus column horizontally adjacent to a newly landed solid block.
fn pop_adjacent_cactus_on_land(w: world::World&, drop_store: drops::Store&, dim: i32, bx: i32, by: i32, bz: i32) {
    let max_y = dim_max_y(dim);
    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];
    for d in 4 {
        let nx = bx + dx4[d];
        let nz = bz + dz4[d];
        var cy = by;
        while cy <= max_y {
            let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, cy, nz);
            if !ok || !is_cactus_state(nb) { break; }
            world::set_block_dim(w, dim, nx, cy, nz, blocks::AIR);
            drop_broken_falling_block(w, drop_store, dim, nx, cy + 0.5, nz, nb);
            cy++;
        }
    }
}

// Convert due scheduled gravity ticks into live FallingBlock entities.
// Solidifies concrete powder immediately if touching water; otherwise sets source cell to AIR and spawns FallingBlock.
fn spawn_due_from_world(s: Store&, w: world::World&) -> i32 {
    g_fall_due.clear();
    world::drain_due_gravity(w, g_fall_due);
    var spawned: i32 = 0;
    for st in g_fall_due {
        let min_y = dim_min_y(st.dim);
        let max_y = dim_max_y(st.dim);
        if st.y <= min_y || st.y > max_y { continue; }
        let cur = world::get_block_dim(w, st.dim, st.x, st.y, st.z);
        if !blocks::has_gravity(cur) { continue; }
        let concrete_id, is_powder = concrete_powder_to_concrete(cur);
        if is_powder && touches_water(w, st.dim, st.x, st.y, st.z) {
            world::set_block_dim(w, st.dim, st.x, st.y, st.z, concrete_id);
            continue;
        }
        if !can_gravity_detach(w, st.dim, st.x, st.y, st.z, cur, max_y) { continue; }
        world::set_block_dim(w, st.dim, st.x, st.y, st.z, blocks::AIR);
        pop_column_above_on_fall(s, w, st.dim, st.x, st.y + 1, st.z);
        let _ = spawn_dim(s, st.dim, st.x, st.y, st.z, cur);
        spawned++;
    }
    return spawned;
}

// Vanilla FallingBlockEntity drops blockState.getBlock().asItem() directly (e.g. gravel always
// drops gravel, never flint; suspicious_sand/gravel shatter with no drop).
fn drop_broken_falling_block(w: world::World&, drop_store: drops::Store&, dim: i32, bx: i32, drop_y: f64, bz: i32, block_state: u16) {
    if is_suspicious_block(block_state) { return; }
    g_fall_name.clear();
    blocks::append_name(block_state, g_fall_name);
    let direct_id = item::id_by_name(g_fall_name);
    if direct_id != 0 {
        let _ = drops::spawn_dim(drop_store, dim, bx + 0.5, drop_y, bz + 0.5, item::ItemStack { item_id: direct_id, count: 1 });
        return;
    }
    let res = loot::eval_block_loot(block_state, false, 0, w.rng_state);
    if !item::is_empty(res.stack) {
        let _ = drops::spawn_dim(drop_store, dim, bx + 0.5, drop_y, bz + 0.5, res.stack);
    }
}

// Step all active FallingBlock entities by one 20Hz physics tick.
// Sweeps every crossed Y cell to prevent high-velocity tunneling through 1-block-thick floors or water.
// Landed blocks solidify back into world blocks (or drop as items if hitting a non-replaceable obstacle like a torch or bottom slab).
fn tick_world(s: Store&, w: world::World&, drop_store: drops::Store&) {
    for &pp in s.pending_pops {
        drop_broken_falling_block(w, drop_store, pp.dim, pp.x, pp.y + 0.5, pp.z, pp.block_state);
    }
    s.pending_pops.clear();
    for &fb in s.blocks {
        if !fb.alive { continue; }
        if blocks::is_air_like(fb.block_state) {
            fb.alive = false;
            continue;
        }
        if !is_finite(fb.x) || !is_finite(fb.y) || !is_finite(fb.z) || !is_finite(fb.vy)
            || fb.x < -30000000.0 || fb.x > 30000000.0 || fb.z < -30000000.0 || fb.z > 30000000.0 {
            fb.alive = false;
            continue;
        }
        if !is_finite(fb.start_y) { fb.start_y = fb.y; }
        fb.age_ticks++;
        fb.vy -= FALLING_GRAVITY;
        let next_y = fb.y + fb.vy;
        if !is_finite(next_y) {
            fb.alive = false;
            continue;
        }
        let bx = floor(fb.x) as i32;
        let bz = floor(fb.z) as i32;

        let min_y = dim_min_y(fb.dim);
        let max_y = dim_max_y(fb.dim);
        let fy_start = floor(fb.y);
        let fy_end = floor(next_y);
        let start_cell_y: i32 = if fy_start > max_y { max_y } else if fy_start < min_y - 1 { min_y - 1 } else { fy_start as i32 };
        let end_cell_y:   i32 = if fy_end < min_y { min_y } else if fy_end > max_y + 1 { max_y + 1 } else { fy_end as i32 };
        let concrete_id, is_powder = concrete_powder_to_concrete(fb.block_state);
        var sy = start_cell_y;
        var resolved = false;
        while sy >= end_cell_y {
            let hit = world::get_block_dim(w, fb.dim, bx, sy, bz);
            if !blocks::is_solid(hit) {
                if is_powder && (blocks::is_water(hit) || blocks::is_waterlogged(hit)) {
                    let place_y = if can_place_landed(hit) { sy } else { sy + 1 };
                    let can_place_water = place_y >= min_y && place_y <= max_y
                        && (place_y == sy || can_place_landed(world::get_block_dim(w, fb.dim, bx, place_y, bz)));
                    if can_place_water {
                        world::set_block_dim(w, fb.dim, bx, place_y, bz, concrete_id);
                        pop_adjacent_cactus_on_land(w, drop_store, fb.dim, bx, place_y, bz);
                    } else {
                        drop_broken_falling_block(w, drop_store, fb.dim, bx, place_y, bz, concrete_id);
                    }
                    fb.y = place_y;
                    fb.vy = 0.0;
                    fb.alive = false;
                    resolved = true;
                    break;
                }
                sy--;
                continue;
            }
            if blocks::is_solid(hit) {
                let land_y = sy + 1;
                let fall_dist = fb.start_y - land_y;
                var placed_state = fb.block_state;
                var anvil_destroyed = false;

                if is_anvil(fb.block_state) && fall_dist > 1.0 {
                    let dmg = anvil_fall_damage(fb.block_state, fall_dist);
                    fb.impact_damage = dmg;
                    let degrade_pct = anvil_degrade_chance_pct(fb.block_state, fall_dist);
                    var anvil_degraded = false;
                    if (w.rng_state.rand_int(100) as i32) < degrade_pct {
                        let next_anvil, survived = degrade_anvil_state(fb.block_state);
                        placed_state = next_anvil;
                        anvil_degraded = true;
                        anvil_destroyed = !survived;
                    }
                    s.last_impacts.push(AnvilImpact {
                        dim:           fb.dim,
                        x:             bx,
                        y:             land_y,
                        z:             bz,
                        fall_distance: fall_dist,
                        damage:        dmg,
                        degraded:      anvil_degraded,
                        destroyed:     anvil_destroyed,
                    });
                } else if is_powder && land_y >= min_y && land_y <= max_y && touches_water(w, fb.dim, bx, land_y, bz) {
                    placed_state = concrete_id;
                }

                let in_bounds = land_y >= min_y && land_y <= max_y;
                let dest = if in_bounds { world::get_block_dim(w, fb.dim, bx, land_y, bz) } else { blocks::AIR };
                if anvil_destroyed {
                    // Damaged anvil shattered completely on impact (no block placed, no item drop).
                } else if is_suspicious_block(placed_state) {
                    // Vanilla BrushableBlock (suspicious_sand/gravel): shatters on any landing with no block placed and no drop.
                } else if is_pointed_dripstone(placed_state) {
                    // Vanilla PointedDripstoneBlock.onBrokenAfterFall: falling dripstone always breaks into an item drop.
                    drop_broken_falling_block(w, drop_store, fb.dim, bx, land_y, bz, placed_state);
                } else if !in_bounds {
                    // Landed outside dimension build height bounds: break into an item drop instead of out-of-range write.
                    drop_broken_falling_block(w, drop_store, fb.dim, bx, land_y, bz, placed_state);
                } else if is_partial_break_support(hit) {
                    // Landed on a non-full-top solid block (e.g. bottom slab): break at partial top height.
                    drop_broken_falling_block(w, drop_store, fb.dim, bx, sy + 0.5, bz, placed_state);
                } else if !can_place_landed(dest) {
                    // Landed onto a non-replaceable obstacle (e.g. torch, flower, button): break into an item drop.
                    drop_broken_falling_block(w, drop_store, fb.dim, bx, land_y, bz, placed_state);
                } else {
                    world::set_block_dim(w, fb.dim, bx, land_y, bz, placed_state);
                    if blocks::is_solid(placed_state) {
                        pop_adjacent_cactus_on_land(w, drop_store, fb.dim, bx, land_y, bz);
                    }
                }
                fb.y = land_y;
                fb.vy = 0.0;
                fb.alive = false;
                resolved = true;
                break;
            }
            sy--;
        }
        if !resolved {
            fb.y = next_y;
            fb.vy *= FALLING_AIR_DRAG;
            if fb.age_ticks > MAX_FALLING_TICKS || (fb.age_ticks > 100 && fy_end > max_y) {
                drop_broken_falling_block(w, drop_store, fb.dim, bx, fb.y, bz, fb.block_state);
                fb.alive = false;
            } else if next_y < min_y {
                fb.alive = false;
            }
        }
    }
    compact_dead(s);
}

fn active_count(s: Store&) -> i64 {
    var c: i64 = 0;
    for fb in s.blocks {
        if fb.alive { c++; }
    }
    return c;
}
