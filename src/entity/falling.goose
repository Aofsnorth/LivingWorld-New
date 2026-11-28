// Edition-agnostic FallingBlock entity store & vanilla 20Hz gravity physics
// (sand, red sand, gravel, concrete powder, anvil, dragon egg, etc.).
namespace falling;

import std;
import math;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import world.chunk;
import world.world;
import entity.drops;

const FALLING_GRAVITY:   f64 = 0.04;
const FALLING_AIR_DRAG:  f64 = 0.98;
const MAX_FALLING_TICKS: i32 = 600;
const VOID_Y:            f64 = -64.0;

struct FallingBlock {
    id:               i64,
    block_state:      u16,
    x:                f64,
    y:                f64,
    z:                f64,
    vy:               f64  = 0.0,
    age_ticks:        i32  = 0,
    alive:            bool = true,
    spawned_net:      bool = false,
    despawn_notified: bool = false,
}

root struct Store {
    next_id: i64                = 70000,
    blocks:  FallingBlock[>..<] = [],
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

fn spawn(s: Store&, bx: i32, by: i32, bz: i32, block_state: u16) -> i64 {
    let id = s.next_id;
    s.next_id++;
    insert_falling(s, FallingBlock {
        id:          id,
        block_state: block_state,
        x:           bx + 0.5,
        y:           by,
        z:           bz + 0.5,
    });
    return id;
}

// Convert due scheduled gravity ticks into live FallingBlock entities.
// Sets source cell to AIR (triggering BlockChange broadcasts + cascade tick for blocks above).
fn spawn_due_from_world(s: Store&, w: world::World&) -> i32 {
    var due: world::ScheduledTick[>..] = [];
    world::drain_due_gravity(w, due);
    var spawned: i32 = 0;
    for st in due {
        if st.dim != world::DIM_OVERWORLD || st.y <= chunk::MIN_Y { continue; }
        let cur = world::get_block(w, st.x, st.y, st.z);
        if !blocks::has_gravity(cur) { continue; }
        let below = world::get_block(w, st.x, st.y - 1, st.z);
        if !can_fall_into(below) { continue; }
        world::set_block(w, st.x, st.y, st.z, blocks::AIR);
        let _ = spawn(s, st.x, st.y, st.z, cur);
        spawned++;
    }
    return spawned;
}

fn drop_broken_falling_block(w: world::World&, drop_store: drops::Store&, bx: i32, by: i32, bz: i32, block_state: u16) {
    let res = loot::eval_block_loot(block_state, false, 0, w.rng_state);
    if !item::is_empty(res.stack) {
        let _ = drops::spawn(drop_store, bx + 0.5, by + 0.5, bz + 0.5, res.stack);
    }
}

// Step all active FallingBlock entities by one 20Hz physics tick.
// Landed blocks solidify back into world blocks (or drop as items if hitting a non-replaceable obstacle like a torch).
fn tick_world(s: Store&, w: world::World&, drop_store: drops::Store&) {
    for &fb in s.blocks {
        if !fb.alive { continue; }
        fb.age_ticks++;
        fb.vy -= FALLING_GRAVITY;
        let next_y = fb.y + fb.vy;
        let bx = floor(fb.x) as i32;
        let bz = floor(fb.z) as i32;

        if next_y < VOID_Y {
            fb.alive = false;
            continue;
        }
        if fb.age_ticks > MAX_FALLING_TICKS {
            drop_broken_falling_block(w, drop_store, bx, floor(fb.y) as i32, bz, fb.block_state);
            fb.alive = false;
            continue;
        }

        let check_y = floor(next_y) as i32;
        let hit = world::get_block(w, bx, check_y, bz);
        if blocks::is_solid(hit) {
            let land_y = check_y + 1;
            let dest = world::get_block(w, bx, land_y, bz);
            if can_place_landed(dest) {
                world::set_block(w, bx, land_y, bz, fb.block_state);
            } else {
                // Landed onto a non-replaceable obstacle (e.g. torch, flower, button): break into an item drop.
                drop_broken_falling_block(w, drop_store, bx, land_y, bz, fb.block_state);
            }
            fb.y = land_y;
            fb.vy = 0.0;
            fb.alive = false;
        } else {
            fb.y = next_y;
            fb.vy *= FALLING_AIR_DRAG;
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
