// Player damage, attack cooldowns, swim/crit validation, movement/fall, and collision guards.
namespace player;

import std;
import os;
import math;
import gameplay.blocks;
import world.world;
import entity.player.types;
import entity.player.inventory;
import entity.player.effects;

// --- Damage, Fall, Crit & Movement ---

import entity.player.vitals_combat;

// Hoisted non-aliasing module-level scratch buffers for zero-allocation hot-path block checks.
var g_place_name_buf:  u8[>..] = [];
var g_place_state_buf: u8[>..] = [];
var g_coll_name_buf:   u8[>..] = [];
var g_coll_state_buf:  u8[>..] = [];
var g_ice_name_buf:    u8[>..] = [];
var g_suff_name_buf:   u8[>..] = [];
var g_ps_name_buf:     u8[>..] = [];

const FREEZE_CD_CAP: i64 = 128;
var g_freeze_cd_eids:   i32[128] = [-1; 128];
var g_freeze_cd_ticks:  i32[128] = [0; 128];
var g_freeze_cd_cursor: i64      = 0;

fn freeze_cd_get(entity_id: i32) -> i32 {
    for i in FREEZE_CD_CAP {
        if g_freeze_cd_eids[i] == entity_id {
            return g_freeze_cd_ticks[i];
        }
    }
    return 0;
}

fn freeze_cd_set(entity_id: i32, ticks: i32) {
    var free_idx: i64 = -1;
    for i in FREEZE_CD_CAP {
        if g_freeze_cd_eids[i] == entity_id {
            g_freeze_cd_ticks[i] = ticks;
            return;
        }
        if free_idx < 0 && g_freeze_cd_eids[i] < 0 {
            free_idx = i;
        }
    }
    let slot = if free_idx >= 0 { free_idx } else { g_freeze_cd_cursor };
    if free_idx < 0 {
        g_freeze_cd_cursor = (g_freeze_cd_cursor + 1) & (FREEZE_CD_CAP - 1);
    }
    g_freeze_cd_eids[slot] = entity_id;
    g_freeze_cd_ticks[slot] = ticks;
}

fn freeze_cd_clear(entity_id: i32) {
    for i in FREEZE_CD_CAP {
        if g_freeze_cd_eids[i] == entity_id {
            g_freeze_cd_eids[i] = -1;
            g_freeze_cd_ticks[i] = 0;
            return;
        }
    }
}

fn mark_server_teleport(p: Player&, x: f64, y: f64, z: f64, grace_ns: i64) {
    p.tp_pending = true;
    p.tp_x = x;
    p.tp_y = y;
    p.tp_z = z;
    p.tp_grace_until_ns = clock_ns() + grace_ns;
    p.last_move_ns = 0;
    p.step_dist = 0.0;
}

// Accumulate horizontal walk distance when grounded and neither sneaking, flying,
// swimming, dead, nor in spectator mode. Returns true once per ~1.67-block step cadence.
fn advance_step_distance(p: Player&, old_x: f64, old_z: f64, nx: f64, nz: f64, on_ground: bool) -> bool {
    if !on_ground || p.sneaking || p.flying || p.swimming || p.gamemode == 3 || !p.alive {
        return false;
    }
    let dx = nx - old_x;
    let dz = nz - old_z;
    let hdist = sqrt(dx * dx + dz * dz);
    if !is_finite(hdist) || hdist <= 0.0001 || hdist > 4.0 {
        return false;
    }
    p.step_dist += hdist;
    if p.step_dist >= STEP_DISTANCE_THRESHOLD {
        p.step_dist -= STEP_DISTANCE_THRESHOLD;
        if p.step_dist >= STEP_DISTANCE_THRESHOLD {
            p.step_dist = 0.0;
        }
        return true;
    }
    return false;
}

// Resolve the supporting block state beneath the player's feet for footstep sound selection.
fn step_block_under_feet_dim(w: world::World&, dim: i32, x: f64, feet_y: f64, z: f64) -> u16 {
    let bx = floor(x) as i32;
    let bz = floor(z) as i32;
    let by = floor(feet_y - 0.2) as i32;
    let blk = world::get_block_or_air_dim(w, dim, bx, by, bz);
    if blk != blocks::AIR && !blocks::is_fluid(blk) {
        return blk;
    }
    let by2 = floor(feet_y - 0.5) as i32;
    if by2 != by {
        let blk2 = world::get_block_or_air_dim(w, dim, bx, by2, bz);
        if blk2 != blocks::AIR && !blocks::is_fluid(blk2) {
            return blk2;
        }
    }
    return blocks::AIR;
}

fn step_block_under_feet(w: world::World&, x: f64, feet_y: f64, z: f64) -> u16 {
    return step_block_under_feet_dim(w, world::DIM_OVERWORLD, x, feet_y, z);
}

fn str_contains_bytes(hay: const u8[:], needle: const u8[:]) -> bool {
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

// Vanilla Java 26.3 unified player pose dimensions (`Player.POSES` / `EntityDimensions`):
// - Sleeping:          width 0.2, height 0.2, eye 0.2
// - Swimming / Elytra: width 0.6, height 0.6, eye 0.4
// - Sneaking:          width 0.6, height 1.5, eye 1.27
// - Standing:          width 0.6, height 1.8, eye 1.62
fn player_pose_height(p: Player&) -> f64 {
    if p.sleeping { return 0.2; }
    if p.swimming || p.elytra_flying { return 0.6; }
    if p.sneaking { return 1.5; }
    return 1.8;
}

fn player_pose_width(p: Player&) -> f64 {
    if p.sleeping { return 0.2; }
    return 0.6;
}

fn player_eye_height(p: Player&) -> f64 {
    if p.sleeping { return 0.2; }
    if p.swimming || p.elytra_flying { return 0.4; }
    if p.sneaking { return 1.27; }
    return 1.62;
}

fn block_intersects_any_player_impl(
    mgr:        Manager&,
    filter_dim: bool,
    dim:        i32,
    bx:         i32,
    by:         i32,
    bz:         i32,
    min_y_off:  f64,
    max_y_off:  f64,
) -> bool {
    let eps: f64 = 0.001;
    let bmin_x = bx + eps;
    let bmax_x = bx + 1.0 - eps;
    let bmin_y = by + min_y_off + eps;
    let bmax_y = by + max_y_off - eps;
    let bmin_z = bz + eps;
    let bmax_z = bz + 1.0 - eps;
    for &p in mgr.players {
        if !p.online || !p.alive || p.gamemode == 3 { continue; }
        if filter_dim && p.dim != dim { continue; }
        let ph = player_pose_height(p);
        let half_w = player_pose_width(p) * 0.5;
        if (p.x + half_w) > bmin_x && (p.x - half_w) < bmax_x
            && (p.y + ph) > bmin_y && p.y < bmax_y
            && (p.z + half_w) > bmin_z && (p.z - half_w) < bmax_z {
            return true;
        }
    }
    return false;
}

// Dimension-scoped block-placement overlap check (only tests players in `dim`).
fn block_intersects_any_player_dim(
    mgr:       Manager&,
    dim:       i32,
    bx:        i32,
    by:        i32,
    bz:        i32,
    min_y_off: f64,
    max_y_off: f64,
) -> bool {
    return block_intersects_any_player_impl(mgr, true, dim, bx, by, bz, min_y_off, max_y_off);
}

// Legacy unscoped overload kept until protocol callers migrate to `block_intersects_any_player_dim`.
fn block_intersects_any_player(
    mgr:       Manager&,
    bx:        i32,
    by:        i32,
    bz:        i32,
    min_y_off: f64,
    max_y_off: f64,
) -> bool {
    return block_intersects_any_player_impl(mgr, false, world::DIM_OVERWORLD, bx, by, bz, min_y_off, max_y_off);
}

fn place_block_y_bounds(place_state: u16) -> f64, f64 {
    var min_y_off: f64 = 0.0;
    var max_y_off: f64 = 1.0;
    g_place_name_buf.clear();
    blocks::append_name(place_state, g_place_name_buf);
    if str_contains_bytes(g_place_name_buf, "slab") {
        g_place_state_buf.clear();
        blocks::append_canonical_state(place_state, g_place_state_buf);
        if str_contains_bytes(g_place_state_buf, "type=bottom") {
            max_y_off = 0.5;
        } else if str_contains_bytes(g_place_state_buf, "type=top") {
            min_y_off = 0.5;
        }
    }
    return min_y_off, max_y_off;
}

// Dimension-scoped vanilla block-placement collision guard: rejects solid block placements
// overlapping any player's hitbox in `dim`.
fn can_place_block_at_dim(mgr: Manager&, dim: i32, bx: i32, by: i32, bz: i32, place_state: u16) -> bool {
    if !blocks::is_solid(place_state) { return true; }
    let min_y_off, max_y_off = place_block_y_bounds(place_state);
    return !block_intersects_any_player_dim(mgr, dim, bx, by, bz, min_y_off, max_y_off);
}

// Vanilla block-placement collision guard (legacy unscoped overload; prefer `can_place_block_at_dim`).
fn can_place_block_at(mgr: Manager&, bx: i32, by: i32, bz: i32, place_state: u16) -> bool {
    if !blocks::is_solid(place_state) { return true; }
    let min_y_off, max_y_off = place_block_y_bounds(place_state);
    return !block_intersects_any_player(mgr, bx, by, bz, min_y_off, max_y_off);
}

// Fast-path common full-cube opaque solid blocks (collision height 1.0, suffocating, non-ice, non-powder-snow)
// to avoid C-registry name stringification on hot player movement/collision/suffocation ticks.
fn is_common_full_cube_block(id: u16) -> bool {
    return id == blocks::STONE || id == blocks::GRASS_BLOCK || id == blocks::DIRT
        || id == blocks::COBBLESTONE || id == blocks::DEEPSLATE || id == blocks::BEDROCK
        || id == blocks::SAND || id == blocks::RED_SAND || id == blocks::GRAVEL
        || id == blocks::GRANITE || id == blocks::DIORITE || id == blocks::ANDESITE
        || id == blocks::OAK_PLANKS || id == blocks::OAK_LOG || id == blocks::OBSIDIAN
        || id == blocks::SNOW_BLOCK || id == blocks::NETHERRACK || id == blocks::MYCELIUM
        || id == blocks::END_STONE || id == blocks::MAGMA_BLOCK || id == blocks::CRAFTING_TABLE
        || id == blocks::FURNACE || id == blocks::FURNACE_LIT || id == blocks::TNT
        || id == blocks::COAL_ORE || id == blocks::IRON_ORE || id == blocks::GOLD_ORE
        || id == blocks::DIAMOND_ORE || id == blocks::GLOWSTONE
        || id == blocks::REDSTONE_LAMP || id == blocks::REDSTONE_LAMP_LIT;
}

fn is_ice_block(id: u16) -> bool {
    if id == blocks::ICE { return true; }
    if !blocks::is_solid(id) || blocks::is_air_like(id) || blocks::is_fluid(id)
        || is_common_full_cube_block(id) || blocks::is_leaves(id)
        || id == blocks::GLASS || id == blocks::SOUL_SAND {
        return false;
    }
    g_ice_name_buf.clear();
    blocks::append_name(id, g_ice_name_buf);
    return g_ice_name_buf == "minecraft:packed_ice" || g_ice_name_buf == "minecraft:blue_ice"
        || g_ice_name_buf == "minecraft:frosted_ice";
}

// --- PL2: Java 26.3 Collision Shapes, Step-Up (0.6m), Suffocation & Entity Push ---

const STEP_UP_HEIGHT:     f64 = 0.6;
const MAX_FROZEN_TICKS:   i32 = 140;
const FREEZE_DAMAGE_TICK: i32 = 40;

fn wearing_leather_boots(p: Player&) -> bool {
    let boots = p.inventory[SLOT_BOOTS];
    if item::is_empty(boots) { return false; }
    return item::props(boots.item_id).name == "minecraft:leather_boots";
}

fn wearing_any_leather_armor(p: Player&) -> bool {
    for slot in SLOT_BOOTS..SLOT_HELMET + 1 {
        let st = p.inventory[slot];
        if !item::is_empty(st) && starts_with(item::props(st.item_id).name, "minecraft:leather_") {
            return true;
        }
    }
    return false;
}

// Returns the top collision height [0.0..1.5] of block `id` at cell `by` relative to `by`,
// or 0.0 if passable for the player's current state (scaffolding/powder_snow depend on
// player_y, sneaking, and leather boots per Java 26.3).
fn block_collision_height(
    id:                u16,
    player_y:          f64,
    by:                i32,
    sneaking:          bool,
    has_leather_boots: bool,
) -> f64 {
    if blocks::is_air_like(id) || blocks::is_fluid(id)
        || id == blocks::SHORT_GRASS || id == blocks::RED_SHRUB || id == blocks::SEAGRASS
        || id == blocks::TORCH || id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE
        || id == blocks::WHEAT || id == blocks::SUGAR_CANE {
        return 0.0;
    }
    // Fast-path common full-cube non-slab terrain blocks without string lookup.
    if is_common_full_cube_block(id) || id == blocks::GLASS || id == blocks::ICE
        || blocks::is_leaves(id) || (id >= blocks::CACTUS && id < blocks::CACTUS + 16) {
        return 1.0;
    }
    if id == blocks::SOUL_SAND { return 0.875; }
    if id >= blocks::FARMLAND && id <= blocks::FARMLAND + 7 { return 0.9375; }
    g_coll_name_buf.clear();
    blocks::append_name(id, g_coll_name_buf);
    if g_coll_name_buf == "minecraft:powder_snow" {
        if has_leather_boots && !sneaking && player_y >= by + 1.0 - 0.001 {
            return 1.0;
        }
        return 0.0;
    }
    if g_coll_name_buf == "minecraft:scaffolding" {
        if !sneaking && player_y >= by + 1.0 - 0.001 {
            return 1.0;
        }
        return 0.0;
    }
    if g_coll_name_buf == "minecraft:cobweb" || g_coll_name_buf == "minecraft:sweet_berry_bush"
        || g_coll_name_buf == "minecraft:ladder" || g_coll_name_buf == "minecraft:vine" {
        return 0.0;
    }
    if ends_with(g_coll_name_buf, "_slab") {
        g_coll_state_buf.clear();
        blocks::append_canonical_state(id, g_coll_state_buf);
        if str_contains_bytes(g_coll_state_buf, "type=top") || str_contains_bytes(g_coll_state_buf, "type=double") {
            return 1.0;
        }
        return 0.5;
    }
    if !blocks::is_solid(id) { return 0.0; }
    if ends_with(g_coll_name_buf, "_fence") || ends_with(g_coll_name_buf, "_wall")
        || ends_with(g_coll_name_buf, "_fence_gate") {
        return 1.5;
    }
    if g_coll_name_buf == "minecraft:soul_sand" || g_coll_name_buf == "minecraft:mud" { return 0.875; }
    if g_coll_name_buf == "minecraft:farmland" || g_coll_name_buf == "minecraft:dirt_path"
        || g_coll_name_buf == "minecraft:honey_block" {
        return 0.9375;
    }
    if ends_with(g_coll_name_buf, "_carpet") { return 0.0625; }
    if ends_with(g_coll_name_buf, "_stairs") { return 1.0; }
    return 1.0;
}

// Vanilla Java 26.3 0.6m auto-step-up check for a player moving onto (target_x, target_z).
// Returns (can_step, new_y).
fn resolve_step_up(w: world::World&, p: Player&, target_x: f64, target_z: f64) -> bool, f64 {
    if !p.on_ground || p.gamemode == 3 { return false, p.y; }
    let bx = floor(target_x) as i32;
    let by = floor(p.y) as i32;
    let bz = floor(target_z) as i32;
    let blk = world::get_block_or_air_dim(w, p.dim, bx, by, bz);
    let has_leather_boots = wearing_leather_boots(p);
    let h = block_collision_height(blk, p.y, by, p.sneaking, has_leather_boots);
    if h <= 0.0 { return true, p.y; }
    let top_y = by + h;
    let rise = top_y - p.y;
    if rise <= 0.0 { return true, p.y; }
    if rise > STEP_UP_HEIGHT + 0.0001 { return false, p.y; }
    // Verify headroom using unified Vanilla pose height.
    let ph = player_pose_height(p);
    let head_by = floor(top_y + ph - 0.001) as i32;
    var cy = floor(top_y + 0.001) as i32;
    while cy <= head_by {
        let cb = world::get_block_or_air_dim(w, p.dim, bx, cy, bz);
        let cbh = block_collision_height(cb, top_y, cy, p.sneaking, has_leather_boots);
        if cbh > 0.0 && cy + cbh > top_y + 0.001 {
            return false, p.y;
        }
        cy++;
    }
    return true, top_y;
}

// Vanilla Java 26.3 full-cube suffocation predicate (excludes transparent/partial blocks).
fn is_suffocating_block(id: u16) -> bool {
    if !blocks::is_solid(id) || blocks::is_air_like(id) || blocks::is_fluid(id) { return false; }
    if is_common_full_cube_block(id) || (id >= blocks::CACTUS && id < blocks::CACTUS + 16) {
        return true;
    }
    if id == blocks::GLASS || id == blocks::ICE || id == blocks::SOUL_SAND
        || (id >= blocks::FARMLAND && id <= blocks::FARMLAND + 7)
        || id == blocks::CHEST || (id >= blocks::ANVIL && id <= blocks::ANVIL + 3)
        || blocks::is_leaves(id) {
        return false;
    }
    g_suff_name_buf.clear();
    blocks::append_name(id, g_suff_name_buf);
    if g_suff_name_buf == "minecraft:glass" || ends_with(g_suff_name_buf, "_glass")
        || ends_with(g_suff_name_buf, "_glass_pane") || ends_with(g_suff_name_buf, "_leaves")
        || ends_with(g_suff_name_buf, "_slab") || ends_with(g_suff_name_buf, "_stairs")
        || ends_with(g_suff_name_buf, "_fence") || ends_with(g_suff_name_buf, "_wall")
        || ends_with(g_suff_name_buf, "_carpet") || g_suff_name_buf == "minecraft:scaffolding"
        || g_suff_name_buf == "minecraft:powder_snow" || g_suff_name_buf == "minecraft:ice"
        || g_suff_name_buf == "minecraft:slime_block" || g_suff_name_buf == "minecraft:honey_block"
        || g_suff_name_buf == "minecraft:soul_sand" || g_suff_name_buf == "minecraft:farmland"
        || g_suff_name_buf == "minecraft:dirt_path"
        || ends_with(g_suff_name_buf, "_door") || ends_with(g_suff_name_buf, "_trapdoor")
        || ends_with(g_suff_name_buf, "_fence_gate") || ends_with(g_suff_name_buf, "_bed")
        || ends_with(g_suff_name_buf, "_chest") || g_suff_name_buf == "minecraft:chest"
        || ends_with(g_suff_name_buf, "_anvil") || g_suff_name_buf == "minecraft:anvil"
        || g_suff_name_buf == "minecraft:hopper" || g_suff_name_buf == "minecraft:cauldron"
        || ends_with(g_suff_name_buf, "_cauldron") || g_suff_name_buf == "minecraft:iron_bars"
        || ends_with(g_suff_name_buf, "_button") || ends_with(g_suff_name_buf, "_pressure_plate")
        || ends_with(g_suff_name_buf, "_sign") || ends_with(g_suff_name_buf, "_banner")
        || ends_with(g_suff_name_buf, "_head") || ends_with(g_suff_name_buf, "_skull")
        || g_suff_name_buf == "minecraft:chain" || g_suff_name_buf == "minecraft:lantern"
        || g_suff_name_buf == "minecraft:soul_lantern" || g_suff_name_buf == "minecraft:bell"
        || g_suff_name_buf == "minecraft:brewing_stand" || g_suff_name_buf == "minecraft:enchanting_table"
        || g_suff_name_buf == "minecraft:end_portal_frame" || g_suff_name_buf == "minecraft:lectern"
        || g_suff_name_buf == "minecraft:composter" || g_suff_name_buf == "minecraft:grindstone"
        || g_suff_name_buf == "minecraft:stonecutter" || g_suff_name_buf == "minecraft:daylight_detector"
        || g_suff_name_buf == "minecraft:cake" || g_suff_name_buf == "minecraft:cactus" {
        return false;
    }
    return true;
}

// Tick player eye-level suffocation (1.0 HP inWall every 10 ticks in Survival/Adventure).
fn tick_player_suffocation(p: Player&, w: world::World&) -> f64 {
    if !p.online || !p.alive || p.gamemode == 1 || p.gamemode == 3 {
        p.suffocation_ticks = 0;
        return 0.0;
    }
    let eye_offset = player_eye_height(p);
    let eye_y = p.y + eye_offset;
    let half_w: f64 = player_pose_width(p) * 0.4; // width * 0.8 / 2
    let min_x = floor(p.x - half_w) as i32;
    let max_x = floor(p.x + half_w) as i32;
    let by = floor(eye_y) as i32;
    let min_z = floor(p.z - half_w) as i32;
    let max_z = floor(p.z + half_w) as i32;
    var occluded = false;
    var bx = min_x;
    while bx <= max_x && !occluded {
        var bz = min_z;
        while bz <= max_z {
            if is_suffocating_block(world::get_block_or_air_dim(w, p.dim, bx, by, bz)) {
                occluded = true;
                break;
            }
            bz++;
        }
        bx++;
    }
    if !occluded {
        p.suffocation_ticks = 0;
        return 0.0;
    }
    p.suffocation_ticks++;
    if p.invuln_ticks > 0 { return 0.0; }
    return apply_damage_with_epf_cause(p, 1.0, false, true, p.protection_epf, "inWall");
}

fn is_powder_snow_block(id: u16) -> bool {
    if blocks::is_air_like(id) || blocks::is_fluid(id) || is_common_full_cube_block(id)
        || blocks::is_leaves(id) || id == blocks::GLASS || id == blocks::ICE
        || id == blocks::SOUL_SAND || id == blocks::SNOW || id == blocks::SHORT_GRASS
        || id == blocks::TORCH || (id >= blocks::CACTUS && id < blocks::CACTUS + 16) {
        return false;
    }
    g_ps_name_buf.clear();
    blocks::append_name(id, g_ps_name_buf);
    return g_ps_name_buf == "minecraft:powder_snow";
}

// Tick powder snow freezing (Java 26.3: +1/tick up to 140, 1 HP every 40 ticks while fully frozen unless leather armor or on fire).
fn tick_player_powder_snow_freeze(p: Player&, w: world::World&, freeze_damage_enabled: bool) -> f64 {
    if !p.online || !p.alive || p.gamemode == 1 || p.gamemode == 3 {
        if p.frozen_ticks != 0 {
            p.frozen_ticks = 0;
            p.meta_dirty = true;
        }
        p.in_powder_snow = false;
        freeze_cd_clear(p.entity_id);
        return 0.0;
    }
    let half_w = player_pose_width(p) * 0.5;
    let min_x = floor(p.x - half_w) as i32;
    let max_x = floor(p.x + half_w) as i32;
    let min_z = floor(p.z - half_w) as i32;
    let max_z = floor(p.z + half_w) as i32;
    let body_h = player_pose_height(p);
    let by0 = floor(p.y) as i32;
    let by1 = floor(p.y + body_h * 0.5) as i32;
    let by2 = floor(p.y + body_h - 0.001) as i32;
    var in_ps = false;
    var sx = min_x;
    while sx <= max_x && !in_ps {
        var sz = min_z;
        while sz <= max_z {
            if is_powder_snow_block(world::get_block_or_air_dim(w, p.dim, sx, by0, sz))
                || (by1 != by0 && is_powder_snow_block(world::get_block_or_air_dim(w, p.dim, sx, by1, sz)))
                || (by2 != by1 && by2 != by0 && is_powder_snow_block(world::get_block_or_air_dim(w, p.dim, sx, by2, sz))) {
                in_ps = true;
                break;
            }
            sz++;
        }
        sx++;
    }
    p.in_powder_snow = in_ps;
    let prev_frozen = p.frozen_ticks;
    var extinguished = false;
    if in_ps && p.on_fire {
        p.on_fire = false;
        p.fire_ticks = cleared_fire_ticks_for();
        p.meta_dirty = true;
        extinguished = true;
    }
    if in_ps && !extinguished && !wearing_any_leather_armor(p) {
        var should_dmg = false;
        if p.frozen_ticks < MAX_FROZEN_TICKS {
            p.frozen_ticks++;
            if p.frozen_ticks >= MAX_FROZEN_TICKS {
                p.frozen_ticks = MAX_FROZEN_TICKS;
                freeze_cd_set(p.entity_id, 0);
                should_dmg = true;
            } else {
                freeze_cd_clear(p.entity_id);
            }
        } else {
            if p.frozen_ticks > MAX_FROZEN_TICKS {
                p.frozen_ticks = MAX_FROZEN_TICKS;
            }
            let next_cd = freeze_cd_get(p.entity_id) + 1;
            if next_cd >= FREEZE_DAMAGE_TICK {
                freeze_cd_set(p.entity_id, 0);
                should_dmg = true;
            } else {
                freeze_cd_set(p.entity_id, next_cd);
            }
        }
        if p.frozen_ticks != prev_frozen {
            p.meta_dirty = true;
        }
        if should_dmg && freeze_damage_enabled {
            return apply_damage_with_epf_cause(p, 1.0, false, true, p.protection_epf, "freeze");
        }
    } else if p.frozen_ticks > 0 {
        p.frozen_ticks -= 2;
        if p.frozen_ticks < 0 { p.frozen_ticks = 0; }
        freeze_cd_clear(p.entity_id);
        if p.frozen_ticks != prev_frozen {
            p.meta_dirty = true;
        }
    } else {
        freeze_cd_clear(p.entity_id);
    }
    return 0.0;
}

// Vanilla Java 26.3 Entity.push impulse between two entities at (ax, az) and (bx, bz).
fn compute_entity_push(ax: f64, az: f64, bx: f64, bz: f64, push_reduction: f64) -> f64, f64 {
    var dx = bx - ax;
    var dz = bz - az;
    let adx = abs(dx);
    let adz = abs(dz);
    var dmax = if adx > adz { adx } else { adz };
    if dmax < 0.01 { return 0.0, 0.0; }
    dmax = sqrt(dmax);
    dx /= dmax;
    dz /= dmax;
    var inv = 1.0 / dmax;
    if inv > 1.0 { inv = 1.0; }
    let scale = 0.05 * (1.0 - push_reduction) * inv;
    return dx * scale, dz * scale;
}

// Effective speed tolerance multiplier for movement anticheat (Speed effect, ice, recent knockback).
fn movement_anticheat_mult(p: Player&, w: world::World&) -> f64 {
    var mult = movement_speed_multiplier(p);
    if mult < 1.0 { mult = 1.0; }
    if p.invuln_ticks > 0 {
        mult *= 2.0;
    }
    let bx = floor(p.x) as i32;
    let by = floor(p.y - 0.1) as i32;
    let bz = floor(p.z) as i32;
    let below, ok = world::get_block_if_loaded_dim(w, p.dim, bx, by, bz);
    if ok && is_ice_block(below) {
        mult *= 1.8;
    }
    if mult > 4.0 { mult = 4.0; }
    return mult;
}
