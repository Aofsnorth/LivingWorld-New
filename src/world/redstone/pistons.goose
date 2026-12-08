// Vanilla Java 26.3 Pistons, Sticky Pistons, Slime/Honey Structure Resolver, QC & B36 Moving Blocks.
//
// Public invariants:
// - `register_moving_piston` deduplicates by `(dim, x, y, z)`, recycles inactive slots, and caps active entries
//   at `MAX_MOVING_PISTONS` (256) without silently evicting live B36 slots (`ensure_moving_piston_slot` settles oldest first).
namespace redstone;

import std;
import gameplay.blocks;
import gameplay.combat;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;

// --- B36 (minecraft:moving_piston) 2-Tick Transition Runtime State -----------------

import world.redstone.pistons_resolve;

const wrsp_I64_MAX:        i64 = 9223372036854775807;
const wrsp_I32_MAX:        i32 = 2147483647;
const wrsp_B36_MAX_WINDOW: i64 = 10;

fn wrsp_b36_finish_tick(age: i64) -> i64 {
    if age > wrsp_I64_MAX - PISTON_B36_TICKS {
        return wrsp_I64_MAX;
    }
    return age + PISTON_B36_TICKS;
}

fn wrsp_b36_within_window(age: i64, finish_tick: i64) -> bool {
    if finish_tick < age { return false; }
    if age < 0 && finish_tick > wrsp_I64_MAX + age { return false; }
    return finish_tick - age <= wrsp_B36_MAX_WINDOW;
}

fn wrsp_clear_piston_head_b36(dim: i32, px: i32, py: i32, pz: i32, extending: bool) {
    for i in g_moving_pistons.len {
        if g_moving_pistons[i].active &&
           g_moving_pistons[i].is_head &&
           g_moving_pistons[i].dim == dim &&
           g_moving_pistons[i].piston_x == px &&
           g_moving_pistons[i].piston_y == py &&
           g_moving_pistons[i].piston_z == pz &&
           g_moving_pistons[i].extending == extending {
            g_moving_pistons[i].active = false;
        }
    }
}

fn register_moving_piston(
    dim:         i32,
    x:           i32,
    y:           i32,
    z:           i32,
    px:          i32,
    py:          i32,
    pz:          i32,
    moved_state: u16,
    facing:      u8,
    extending:   bool,
    is_head:     bool,
    finish_tick: i64,
) -> bool {
    // Reuse existing slot at same (dim, x, y, z) or first inactive slot
    var free_idx: i64 = -1;
    for i in g_moving_pistons.len {
        if g_moving_pistons[i].active &&
           g_moving_pistons[i].dim == dim &&
           g_moving_pistons[i].x == x &&
           g_moving_pistons[i].y == y &&
           g_moving_pistons[i].z == z {
            g_moving_pistons[i] = MovingPistonEntry {
                active:      true,
                dim:         dim,
                x:           x,
                y:           y,
                z:           z,
                piston_x:    px,
                piston_y:    py,
                piston_z:    pz,
                moved_state: moved_state,
                facing:      facing,
                extending:   extending,
                is_head:     is_head,
                finish_tick: finish_tick,
            };
            return true;
        }
        if !g_moving_pistons[i].active && free_idx < 0 {
            free_idx = i;
        }
    }
    let entry = MovingPistonEntry {
        active:      true,
        dim:         dim,
        x:           x,
        y:           y,
        z:           z,
        piston_x:    px,
        piston_y:    py,
        piston_z:    pz,
        moved_state: moved_state,
        facing:      facing,
        extending:   extending,
        is_head:     is_head,
        finish_tick: finish_tick,
    };
    if free_idx >= 0 {
        g_moving_pistons[free_idx] = entry;
        return true;
    }
    if g_moving_pistons.len < MAX_MOVING_PISTONS {
        g_moving_pistons.push(entry);
        return true;
    }
    // Never silently overwrite an active B36 slot (which would orphan it to AIR on tick).
    return false;
}

// Ensures a slot exists in `g_moving_pistons` for `(dim, x, y, z)`.
// When the pool is full, settles the oldest active B36 entry into its destination block state first.
fn ensure_moving_piston_slot(
    w:       world::World&,
    dim:     i32,
    x:       i32,
    y:       i32,
    z:       i32,
    px:      i32,
    py:      i32,
    pz:      i32,
    changed: ChangedBlock[>..]&,
) -> bool {
    for i in g_moving_pistons.len {
        if !g_moving_pistons[i].active { return true; }
        if g_moving_pistons[i].dim == dim &&
           g_moving_pistons[i].x == x &&
           g_moving_pistons[i].y == y &&
           g_moving_pistons[i].z == z {
            return true;
        }
    }
    if g_moving_pistons.len < MAX_MOVING_PISTONS { return true; }

    var oldest_other:      i64 = -1;
    var oldest_other_tick: i64 = 0;
    var oldest_any:        i64 = -1;
    var oldest_any_tick:   i64 = 0;
    for i in g_moving_pistons.len {
        if !g_moving_pistons[i].active { return true; }
        let ft = g_moving_pistons[i].finish_tick;
        if oldest_any < 0 || ft < oldest_any_tick {
            oldest_any = i;
            oldest_any_tick = ft;
        }
        let same_piston = g_moving_pistons[i].dim == dim &&
                          g_moving_pistons[i].piston_x == px &&
                          g_moving_pistons[i].piston_y == py &&
                          g_moving_pistons[i].piston_z == pz;
        if !same_piston && (oldest_other < 0 || ft < oldest_other_tick) {
            oldest_other = i;
            oldest_other_tick = ft;
        }
    }
    let evict_idx = if oldest_other >= 0 { oldest_other } else { oldest_any };
    if evict_idx < 0 || evict_idx >= g_moving_pistons.len { return false; }

    let e = g_moving_pistons[evict_idx];
    g_moving_pistons[evict_idx].active = false;
    if is_moving_piston(world::get_block_dim(w, e.dim, e.x, e.y, e.z)) {
        world::set_block_dim(w, e.dim, e.x, e.y, e.z, e.moved_state);
        if e.dim == dim {
            changed.push(ChangedBlock { x: e.x, y: e.y, z: e.z, state: e.moved_state });
        }
        let _ = notify_observers_dim(w, e.dim, e.x, e.y, e.z);
    }
    return true;
}

fn has_active_b36_for_piston(w: world::World&, dim: i32, px: i32, py: i32, pz: i32, extending: bool) -> bool {
    for &e in g_moving_pistons {
        if e.active && e.dim == dim && e.piston_x == px && e.piston_y == py &&
           e.piston_z == pz && e.extending == extending {
            // Guard against stale entries from a reset world
            if wrsp_b36_within_window(w.age, e.finish_tick) {
                return true;
            }
        }
    }
    return false;
}

// Finalizes all active B36 entries owned by piston `(px, py, pz)`.
// When `discard_head` is true (1-tick pulse abort/spitting), the head B36 becomes AIR
// while pushed blocks land at their destination without being pulled back.
fn finalize_piston_b36(
    w:            world::World&,
    dim:          i32,
    px:           i32,
    py:           i32,
    pz:           i32,
    extending:    bool,
    discard_head: bool,
    changed:      ChangedBlock[>..]&,
) -> bool {
    var any = false;
    for i in g_moving_pistons.len {
        if i >= g_moving_pistons.len { break; }
        if g_moving_pistons[i].active &&
           g_moving_pistons[i].dim == dim &&
           g_moving_pistons[i].piston_x == px &&
           g_moving_pistons[i].piston_y == py &&
           g_moving_pistons[i].piston_z == pz &&
           g_moving_pistons[i].extending == extending {
            let e = g_moving_pistons[i];
            g_moving_pistons[i].active = false;
            if is_moving_piston(world::get_block_dim(w, dim, e.x, e.y, e.z)) {
                let final_state = if discard_head && e.is_head { blocks::AIR } else { e.moved_state };
                world::set_block_dim(w, dim, e.x, e.y, e.z, final_state);
                changed.push(ChangedBlock { x: e.x, y: e.y, z: e.z, state: final_state });
                let _ = notify_observers_dim(w, dim, e.x, e.y, e.z);
            }
            any = true;
        }
    }
    return any;
}

// Deactivates all active B36 entries owned by piston `(px, py, pz)` for the given direction.
fn clear_piston_b36_entries(dim: i32, px: i32, py: i32, pz: i32, extending: bool) {
    for i in g_moving_pistons.len {
        if g_moving_pistons[i].active &&
           g_moving_pistons[i].dim == dim &&
           g_moving_pistons[i].piston_x == px &&
           g_moving_pistons[i].piston_y == py &&
           g_moving_pistons[i].piston_z == pz &&
           g_moving_pistons[i].extending == extending {
            g_moving_pistons[i].active = false;
        }
    }
}

// Scheduled tick handler for a single B36 (`minecraft:moving_piston`) block finishing its 2-tick lifecycle.
fn tick_moving_piston(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);

    var idx: i64 = -1;
    for i in g_moving_pistons.len {
        if g_moving_pistons[i].active &&
           g_moving_pistons[i].dim == dim &&
           g_moving_pistons[i].x == x &&
           g_moving_pistons[i].y == y &&
           g_moving_pistons[i].z == z {
            idx = i;
            break;
        }
    }

    if !is_moving_piston(cur) {
        if idx >= 0 && idx < g_moving_pistons.len {
            let e = g_moving_pistons[idx];
            g_moving_pistons[idx].active = false;
            // If an extending piston's head B36 was overwritten/destroyed (e.g. /fill),
            // break the orphaned extended piston base to match Vanilla PistonHeadBlock.onRemove.
            if e.is_head && e.extending && !(is_piston_head(cur) && get_facing(cur) == e.facing) {
                let pblk = world::get_block_dim(w, dim, e.piston_x, e.piston_y, e.piston_z);
                if is_any_piston(pblk) && get_prop_bool(pblk, "extended") && get_facing(pblk) == e.facing {
                    world::set_block_dim(w, dim, e.piston_x, e.piston_y, e.piston_z, blocks::AIR);
                    let _ = notify_observers_dim(w, dim, e.piston_x, e.piston_y, e.piston_z);
                    return true;
                }
            }
        }
        return false;
    }

    if idx < 0 || idx >= g_moving_pistons.len {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        return true;
    }

    let e = g_moving_pistons[idx];
    if w.age < e.finish_tick && wrsp_b36_within_window(w.age, e.finish_tick) {
        world::schedule_tick(w, dim, x, y, z, e.finish_tick - w.age, world::TICK_KIND_REDSTONE, 0);
        return false;
    }

    g_moving_pistons[idx].active = false;
    world::set_block_dim(w, dim, x, y, z, e.moved_state);
    let _ = notify_observers_dim(w, dim, x, y, z);
    return true;
}

// --- Quasi-Connectivity (QC) Power Query -------------------------------------------

// Vanilla Java 26.3 PistonBaseBlock.getNeighborSignal:
// 1) Any of the 5 faces of `(px, py, pz)` except `facing` is powered, OR
// 2) Quasi-connectivity: any of the 5 faces of `(px, py + 1, pz)` except DOWN is powered.
fn is_piston_powered_dim(w: world::World&, dim: i32, px: i32, py: i32, pz: i32, facing: u8) -> bool {
    if get_power_into_component_dim(w, dim, px, py, pz, facing) > 0 {
        return true;
    }
    if combat::is_bedrock_mechanics() {
        return false;
    }
    if py < wrsp_I32_MAX && get_power_into_component_dim(w, dim, px, py + 1, pz, DIR_DOWN) > 0 {
        return true;
    }
    return false;
}

fn is_piston_powered(w: world::World&, px: i32, py: i32, pz: i32, facing: u8) -> bool {
    return is_piston_powered_dim(w, world::DIM_OVERWORLD, px, py, pz, facing);
}

// --- Piston Extension & Retraction (with B36 2-Tick Lifecycle) ---------------------

// Attempts to extend piston/sticky_piston at `(px, py, pz)`.
// Enforces 12-block push limit, immovable blocks, destroyable blocks, slime/honey adhesion,
// and 2-tick B36 (`moving_piston`) transition.
fn try_extend_piston_dim(w: world::World&, dim: i32, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    let cur = world::get_block_dim(w, dim, px, py, pz);
    if !is_any_piston(cur) || get_prop_bool(cur, "extended") { return false; }

    // If a previous retraction B36 is still in flight for this piston, finish it first
    if has_active_b36_for_piston(w, dim, px, py, pz, false) {
        let _ = finalize_piston_b36(w, dim, px, py, pz, false, false, changed);
    }

    let f = get_facing(cur);
    if f == DIR_NONE { return false; }
    let dx = dir_dx(f);
    let dy = dir_dy(f);
    let dz = dir_dz(f);
    let sticky = is_sticky_piston(cur);

    var to_push:    BlockPos[>..] = [];
    var to_destroy: BlockPos[>..] = [];
    if !resolve_piston_structure_dim(w, dim, px, py, pz, f, true, to_push, to_destroy) {
        return false;
    }

    // Snapshot original states of all pushed blocks before mutating world
    let pslice: const BlockPos[:] = to_push;
    if pslice.len > 12 { return false; }
    var orig_states: u16[12] = [blocks::AIR; 12];
    for i in pslice.len {
        if i < 12 {
            orig_states[i] = world::get_block_dim(w, dim, pslice[i].x, pslice[i].y, pslice[i].z);
        }
    }

    // 1. Break all destroyable blocks (torches, flowers, wire, levers, buttons, etc.) to air
    for dp in to_destroy {
        world::set_block_dim(w, dim, dp.x, dp.y, dp.z, blocks::AIR);
        changed.push(ChangedBlock { x: dp.x, y: dp.y, z: dp.z, state: blocks::AIR });
        let _ = notify_observers_dim(w, dim, dp.x, dp.y, dp.z);
    }

    let b36_state, b36_ok = build_moving_piston_state(f, sticky);
    let finish_tick = wrsp_b36_finish_tick(w.age);

    // 2. Clear source positions to air first (so vacated cells become air)
    for bp in pslice {
        world::set_block_dim(w, dim, bp.x, bp.y, bp.z, blocks::AIR);
        changed.push(ChangedBlock { x: bp.x, y: bp.y, z: bp.z, state: blocks::AIR });
        let _ = notify_observers_dim(w, dim, bp.x, bp.y, bp.z);
    }

    // 3. Place B36 (`moving_piston`) at each destination and schedule 2-tick completion
    for rev in pslice.len {
        let i = pslice.len - 1 - rev;
        if i < 0 || i >= pslice.len || i >= 12 { continue; }
        let dest_x = pslice[i].x + dx;
        let dest_y = pslice[i].y + dy;
        let dest_z = pslice[i].z + dz;
        let moved = orig_states[i];
        if b36_ok &&
           ensure_moving_piston_slot(w, dim, dest_x, dest_y, dest_z, px, py, pz, changed) &&
           register_moving_piston(dim, dest_x, dest_y, dest_z, px, py, pz, moved, f, true, false, finish_tick) {
            world::set_block_dim(w, dim, dest_x, dest_y, dest_z, b36_state);
            changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: b36_state });
            world::schedule_tick(w, dim, dest_x, dest_y, dest_z, PISTON_B36_TICKS, world::TICK_KIND_REDSTONE, 1);
        } else {
            world::set_block_dim(w, dim, dest_x, dest_y, dest_z, moved);
            changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: moved });
        }
    }

    // 4. Place B36 for piston_head at `(px + dx, py + dy, pz + dz)`
    let hx = px + dx;
    let hy = py + dy;
    let hz = pz + dz;
    let head_id, hok = build_piston_head_state(f, sticky);
    if hok {
        if b36_ok &&
           ensure_moving_piston_slot(w, dim, hx, hy, hz, px, py, pz, changed) &&
           register_moving_piston(dim, hx, hy, hz, px, py, pz, head_id, f, true, true, finish_tick) {
            world::set_block_dim(w, dim, hx, hy, hz, b36_state);
            changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: b36_state });
            world::schedule_tick(w, dim, hx, hy, hz, PISTON_B36_TICKS, world::TICK_KIND_REDSTONE, 1);
        } else {
            world::set_block_dim(w, dim, hx, hy, hz, head_id);
            changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: head_id });
        }
    }

    // 5. Mark piston base `extended=true`
    let ext_id, eok = set_bool_prop(cur, "extended", true);
    if eok {
        world::set_block_dim(w, dim, px, py, pz, ext_id);
        changed.push(ChangedBlock { x: px, y: py, z: pz, state: ext_id });
        let _ = notify_observers_dim(w, dim, px, py, pz);
    }
    let _ = notify_observers_dim(w, dim, hx, hy, hz);
    return true;
}

fn try_extend_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    return try_extend_piston_dim(w, world::DIM_OVERWORLD, px, py, pz, changed);
}

// Retracts an extended piston/sticky_piston at `(px, py, pz)`.
// - On 1-tick / 2-game-tick pulse (extension B36 still active): spits out pushed block without pulling!
// - Otherwise: sticky piston resolves slime/honey structure and pulls via 2-tick B36 (ignoring PUSH_ONLY).
fn try_retract_piston_dim(w: world::World&, dim: i32, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    let cur = world::get_block_dim(w, dim, px, py, pz);
    if !is_any_piston(cur) || !get_prop_bool(cur, "extended") { return false; }

    let f = get_facing(cur);
    if f == DIR_NONE { return false; }
    let dx = dir_dx(f);
    let dy = dir_dy(f);
    let dz = dir_dz(f);
    let sticky = is_sticky_piston(cur);
    let hx = px + dx;
    let hy = py + dy;
    let hz = pz + dz;

    // 1-tick / 2-game-tick pulse block spitting (Java-only; Bedrock pistons do not spit blocks).
    if !combat::is_bedrock_mechanics() && has_active_b36_for_piston(w, dim, px, py, pz, true) {
        let _ = finalize_piston_b36(w, dim, px, py, pz, true, true, changed);
        let shblk = world::get_block_dim(w, dim, hx, hy, hz);
        if is_piston_head(shblk) && get_facing(shblk) == f {
            world::set_block_dim(w, dim, hx, hy, hz, blocks::AIR);
            changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: blocks::AIR });
        }
        let ret_id, rok = set_bool_prop(cur, "extended", false);
        if rok {
            world::set_block_dim(w, dim, px, py, pz, ret_id);
            changed.push(ChangedBlock { x: px, y: py, z: pz, state: ret_id });
            let _ = notify_observers_dim(w, dim, px, py, pz);
        }
        let _ = notify_observers_dim(w, dim, hx, hy, hz);
        return true;
    }

    // Remove extended piston_head at `(hx, hy, hz)` only if its facing matches this piston
    let hblk = world::get_block_dim(w, dim, hx, hy, hz);
    if is_piston_head(hblk) && get_facing(hblk) == f {
        world::set_block_dim(w, dim, hx, hy, hz, blocks::AIR);
        changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: blocks::AIR });
    }

    // Sticky piston pulls resolved structure (supports slime/honey adhesion, skips PUSH_ONLY & immovables)
    if sticky {
        var to_pull:    BlockPos[>..] = [];
        var to_destroy: BlockPos[>..] = [];
        if resolve_piston_structure_dim(w, dim, px, py, pz, f, false, to_pull, to_destroy) && to_pull.len > 0 && to_pull.len <= 12 {
            let pslice: const BlockPos[:] = to_pull;
            var orig_states: u16[12] = [blocks::AIR; 12];
            for i in pslice.len {
                if i < 12 {
                    orig_states[i] = world::get_block_dim(w, dim, pslice[i].x, pslice[i].y, pslice[i].z);
                }
            }

            // Destroy any destroyable blocks crushed by pulled slime/honey wings
            for dp in to_destroy {
                world::set_block_dim(w, dim, dp.x, dp.y, dp.z, blocks::AIR);
                changed.push(ChangedBlock { x: dp.x, y: dp.y, z: dp.z, state: blocks::AIR });
                let _ = notify_observers_dim(w, dim, dp.x, dp.y, dp.z);
            }

            // Clear old positions to air
            for bp in pslice {
                world::set_block_dim(w, dim, bp.x, bp.y, bp.z, blocks::AIR);
                changed.push(ChangedBlock { x: bp.x, y: bp.y, z: bp.z, state: blocks::AIR });
                let _ = notify_observers_dim(w, dim, bp.x, bp.y, bp.z);
            }

            let pull_dir = dir_opposite(f);
            let b36_state, b36_ok = build_moving_piston_state(pull_dir, sticky);
            let finish_tick = wrsp_b36_finish_tick(w.age);

            for rev in pslice.len {
                let i = pslice.len - 1 - rev;
                if i < 0 || i >= pslice.len || i >= 12 { continue; }
                let dest_x = pslice[i].x - dx;
                let dest_y = pslice[i].y - dy;
                let dest_z = pslice[i].z - dz;
                let moved = orig_states[i];
                if b36_ok &&
                   ensure_moving_piston_slot(w, dim, dest_x, dest_y, dest_z, px, py, pz, changed) &&
                   register_moving_piston(dim, dest_x, dest_y, dest_z, px, py, pz, moved, pull_dir, false, false, finish_tick) {
                    world::set_block_dim(w, dim, dest_x, dest_y, dest_z, b36_state);
                    changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: b36_state });
                    world::schedule_tick(w, dim, dest_x, dest_y, dest_z, PISTON_B36_TICKS, world::TICK_KIND_REDSTONE, 1);
                } else {
                    world::set_block_dim(w, dim, dest_x, dest_y, dest_z, moved);
                    changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: moved });
                }
            }
        }
    }

    let ret_id, rok = set_bool_prop(cur, "extended", false);
    if rok {
        world::set_block_dim(w, dim, px, py, pz, ret_id);
        changed.push(ChangedBlock { x: px, y: py, z: pz, state: ret_id });
        let _ = notify_observers_dim(w, dim, px, py, pz);
    }
    let _ = notify_observers_dim(w, dim, hx, hy, hz);
    return true;
}

fn try_retract_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    return try_retract_piston_dim(w, world::DIM_OVERWORLD, px, py, pz, changed);
}

fn update_piston_dim(w: world::World&, dim: i32, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) {
    let cur = world::get_block_dim(w, dim, px, py, pz);
    if !is_any_piston(cur) { return; }
    let f = get_facing(cur);
    let powered = is_piston_powered_dim(w, dim, px, py, pz, f);
    let extended = get_prop_bool(cur, "extended");
    // If this piston extended via B36 and its head position was overwritten/destroyed
    // (e.g. by /fill before B36 completed), break the orphaned extended base to AIR.
    if extended && f != DIR_NONE && has_active_b36_for_piston(w, dim, px, py, pz, true) {
        let hx = px + dir_dx(f);
        let hy = py + dir_dy(f);
        let hz = pz + dir_dz(f);
        let hblk = world::get_block_dim(w, dim, hx, hy, hz);
        if !is_moving_piston(hblk) && !(is_piston_head(hblk) && get_facing(hblk) == f) {
            wrsp_clear_piston_head_b36(dim, px, py, pz, true);
            world::set_block_dim(w, dim, px, py, pz, blocks::AIR);
            changed.push(ChangedBlock { x: px, y: py, z: pz, state: blocks::AIR });
            let _ = notify_observers_dim(w, dim, px, py, pz);
            return;
        }
    }
    if powered && !extended {
        let _ = try_extend_piston_dim(w, dim, px, py, pz, changed);
    } else if !powered && extended {
        let _ = try_retract_piston_dim(w, dim, px, py, pz, changed);
    }
}

fn update_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) {
    update_piston_dim(w, world::DIM_OVERWORLD, px, py, pz, changed);
}
