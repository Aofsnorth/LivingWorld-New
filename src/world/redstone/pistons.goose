// Vanilla Java 26.3 Pistons, Sticky Pistons, Slime/Honey Structure Resolver, QC & B36 Moving Blocks.
namespace redstone;

import std;
import gameplay.blocks;
import world.world;
import world.redstone.types;
import world.redstone.power;
import world.redstone.components;

// --- B36 (minecraft:moving_piston) 2-Tick Transition Runtime State -----------------

const PISTON_B36_TICKS:   i64 = 2;
const MAX_MOVING_PISTONS: i64 = 256;

struct MovingPistonEntry {
    active:      bool = false,
    dim:         i32  = 0,
    x:           i32  = 0,
    y:           i32  = 0,
    z:           i32  = 0,
    piston_x:    i32  = 0,
    piston_y:    i32  = 0,
    piston_z:    i32  = 0,
    moved_state: u16  = 0,
    facing:      u8   = 0,
    extending:   bool = false,
    is_head:     bool = false,
    finish_tick: i64  = 0,
}

var g_moving_pistons: MovingPistonEntry[..256] = [];

fn reset_piston_runtime_state() {
    g_moving_pistons.clear();
}

fn is_moving_piston(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:moving_piston";
}

fn is_slime_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:slime_block";
}

fn is_honey_block(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return name == "minecraft:honey_block";
}

fn is_sticky_block(id: u16) -> bool {
    return is_slime_block(id) || is_honey_block(id);
}

// Vanilla Java 26.3 PushReaction.PUSH_ONLY (glazed terracotta never sticks on pull or side).
fn is_push_only_by_piston(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    return has_sub(name, "_glazed_terracotta");
}

// Vanilla Java 26.3 adhesion rule: slime sticks to blocks, honey sticks to blocks,
// slime does NOT stick to honey, and glazed terracotta never sticks.
fn can_stick_to_each_other(a: u16, b: u16) -> bool {
    if is_push_only_by_piston(a) || is_push_only_by_piston(b) { return false; }
    let a_slime = is_slime_block(a);
    let a_honey = is_honey_block(a);
    let b_slime = is_slime_block(b);
    let b_honey = is_honey_block(b);
    if (a_slime && b_honey) || (a_honey && b_slime) { return false; }
    return a_slime || a_honey || b_slime || b_honey;
}

// Vanilla Java 26.3 PushReaction.DESTROY: broken & dropped when pushed; never pulled.
fn is_destroyable_by_piston(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    if blocks::is_fluid(id) { return true; }
    if is_redstone_wire(id) || is_redstone_torch(id) || is_repeater(id) ||
       is_comparator(id) || is_lever(id) || is_button(id) || is_pressure_plate(id) ||
       is_door(id) || is_bell(id) {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:torch" || name == "minecraft:wall_torch" ||
       name == "minecraft:soul_torch" || name == "minecraft:soul_wall_torch" ||
       name == "minecraft:copper_torch" || name == "minecraft:copper_wall_torch" ||
       name == "minecraft:dandelion" || name == "minecraft:poppy" ||
       name == "minecraft:blue_orchid" || name == "minecraft:allium" ||
       name == "minecraft:azure_bluet" || name == "minecraft:oxeye_daisy" ||
       name == "minecraft:cornflower" || name == "minecraft:lily_of_the_valley" ||
       name == "minecraft:wither_rose" || name == "minecraft:torchflower" ||
       name == "minecraft:sunflower" || name == "minecraft:lilac" ||
       name == "minecraft:rose_bush" || name == "minecraft:peony" ||
       name == "minecraft:pitcher_plant" || name == "minecraft:pink_petals" ||
       name == "minecraft:wildflowers" || name == "minecraft:leaf_litter" ||
       name == "minecraft:short_grass" || name == "minecraft:tall_grass" ||
       name == "minecraft:fern" || name == "minecraft:large_fern" ||
       name == "minecraft:dead_bush" || name == "minecraft:bush" ||
       name == "minecraft:firefly_bush" || name == "minecraft:cactus_flower" ||
       name == "minecraft:seagrass" || name == "minecraft:tall_seagrass" ||
       name == "minecraft:kelp" || name == "minecraft:kelp_plant" ||
       name == "minecraft:sugar_cane" || name == "minecraft:bamboo" ||
       name == "minecraft:bamboo_sapling" || name == "minecraft:cactus" ||
       name == "minecraft:vine" || name == "minecraft:glow_lichen" ||
       name == "minecraft:sculk_vein" || name == "minecraft:lily_pad" ||
       name == "minecraft:wheat" || name == "minecraft:carrots" ||
       name == "minecraft:potatoes" || name == "minecraft:beetroots" ||
       name == "minecraft:nether_wart" || name == "minecraft:sweet_berry_bush" ||
       name == "minecraft:cocoa" || name == "minecraft:melon" ||
       name == "minecraft:pumpkin" || name == "minecraft:carved_pumpkin" ||
       name == "minecraft:jack_o_lantern" || name == "minecraft:cobweb" ||
       name == "minecraft:ladder" || name == "minecraft:snow" ||
       name == "minecraft:cake" || name == "minecraft:lantern" ||
       name == "minecraft:soul_lantern" || name == "minecraft:campfire" ||
       name == "minecraft:soul_campfire" || name == "minecraft:flower_pot" ||
       name == "minecraft:tripwire" || name == "minecraft:tripwire_hook" ||
       name == "minecraft:pointed_dripstone" || name == "minecraft:scaffolding" ||
       name == "minecraft:dragon_egg" || name == "minecraft:fire" ||
       name == "minecraft:soul_fire" || name == "minecraft:powder_snow" ||
       name == "minecraft:moss_carpet" || name == "minecraft:pale_moss_carpet" ||
       name == "minecraft:azalea" || name == "minecraft:flowering_azalea" ||
       name == "minecraft:spore_blossom" || name == "minecraft:hanging_roots" ||
       name == "minecraft:big_dripleaf" || name == "minecraft:big_dripleaf_stem" ||
       name == "minecraft:small_dripleaf" || name == "minecraft:sea_pickle" ||
       name == "minecraft:turtle_egg" || name == "minecraft:frogspawn" ||
       name == "minecraft:amethyst_cluster" || name == "minecraft:crimson_fungus" ||
       name == "minecraft:warped_fungus" || name == "minecraft:crimson_roots" ||
       name == "minecraft:warped_roots" || name == "minecraft:nether_sprouts" ||
       name == "minecraft:chorus_plant" || name == "minecraft:chorus_flower" ||
       name == "minecraft:conduit" {
        return true;
    }
    if has_sub(name, "_tulip") || has_sub(name, "_sapling") || has_sub(name, "_mushroom") ||
       has_sub(name, "_carpet") || has_sub(name, "_bed") || has_sub(name, "_banner") ||
       has_sub(name, "_sign") || has_sub(name, "_head") || has_sub(name, "_skull") ||
       has_sub(name, "potted_") || has_sub(name, "_candle") || has_sub(name, "_coral") ||
       has_sub(name, "_amethyst_bud") || has_sub(name, "_stem") ||
       has_sub(name, "shulker_box") {
        return true;
    }
    return false;
}

// Vanilla Java 26.3 immovable blocks for pistons & sticky pistons (PushReaction.BLOCK + Java block entities).
fn is_immovable_by_piston(id: u16) -> bool {
    if id == blocks::BEDROCK || id == blocks::OBSIDIAN || id == blocks::CHEST ||
       id == blocks::FURNACE || id == blocks::FURNACE_LIT {
        return true;
    }
    var name: u8[>..] = [];
    blocks::append_name(id, name);
    if name == "minecraft:crying_obsidian" || name == "minecraft:respawn_anchor" ||
       name == "minecraft:reinforced_deepslate" || name == "minecraft:barrier" ||
       name == "minecraft:end_portal_frame" || name == "minecraft:end_portal" ||
       name == "minecraft:nether_portal" || name == "minecraft:end_gateway" ||
       name == "minecraft:command_block" || name == "minecraft:chain_command_block" ||
       name == "minecraft:repeating_command_block" || name == "minecraft:structure_block" ||
       name == "minecraft:jigsaw" || name == "minecraft:spawner" ||
       name == "minecraft:trial_spawner" || name == "minecraft:vault" ||
       name == "minecraft:beacon" || name == "minecraft:enchanting_table" ||
       name == "minecraft:ender_chest" || name == "minecraft:lodestone" ||
       name == "minecraft:piston_head" || name == "minecraft:moving_piston" ||
       name == "minecraft:trapped_chest" || name == "minecraft:barrel" ||
       name == "minecraft:blast_furnace" || name == "minecraft:smoker" ||
       name == "minecraft:hopper" || name == "minecraft:dispenser" ||
       name == "minecraft:dropper" || name == "minecraft:brewing_stand" ||
       name == "minecraft:jukebox" || name == "minecraft:lectern" ||
       name == "minecraft:crafter" || name == "minecraft:chiseled_bookshelf" ||
       name == "minecraft:decorated_pot" || name == "minecraft:beehive" ||
       name == "minecraft:bee_nest" || name == "minecraft:daylight_detector" ||
       name == "minecraft:sculk_sensor" || name == "minecraft:calibrated_sculk_sensor" ||
       name == "minecraft:sculk_shrieker" || name == "minecraft:sculk_catalyst" ||
       name == "minecraft:suspicious_sand" || name == "minecraft:suspicious_gravel" ||
       name == "minecraft:creaking_heart" || name == "minecraft:test_block" ||
       name == "minecraft:test_instance_block" {
        return true;
    }
    // Extended pistons cannot be pushed or pulled
    if (name == "minecraft:piston" || name == "minecraft:sticky_piston") && get_prop_bool(id, "extended") {
        return true;
    }
    return false;
}

fn build_piston_head_state(f: u8, sticky: bool) -> u16, bool {
    var st: u8[>..] = [];
    format(
        st,
        "minecraft:piston_head[facing=",
        dir_name(f),
        ",short=false,type=",
        if sticky { "sticky" } else { "normal" },
        "]",
    );
    let nid = blocks::id_by_state_str(st);
    if nid >= 0 { return nid as u16, true; }
    return blocks::AIR, false;
}

fn build_moving_piston_state(f: u8, sticky: bool) -> u16, bool {
    var st: u8[>..] = [];
    format(
        st,
        "minecraft:moving_piston[facing=",
        dir_name(f),
        ",type=",
        if sticky { "sticky" } else { "normal" },
        "]",
    );
    let nid = blocks::id_by_state_str(st);
    if nid >= 0 { return nid as u16, true; }
    return blocks::AIR, false;
}

// --- Vanilla Java 26.3 PistonStructureResolver -------------------------------------

fn find_pos_in_list(list: BlockPos[>..]&, x: i32, y: i32, z: i32) -> i64 {
    for i in list.len {
        if list[i].x == x && list[i].y == y && list[i].z == z {
            return i;
        }
    }
    return -1;
}

fn add_unique_destroy(list: BlockPos[>..]&, x: i32, y: i32, z: i32) {
    if find_pos_in_list(list, x, y, z) < 0 {
        list.push(BlockPos { x: x, y: y, z: z });
    }
}

fn can_push_block_at(w: world::World&, x: i32, y: i32, z: i32, allow_destroy: bool, extending: bool) -> bool {
    if y < -64 || y > 319 { return false; }
    let blk = world::get_block(w, x, y, z);
    if blocks::is_air_like(blk) { return true; }
    if is_immovable_by_piston(blk) { return false; }
    if is_destroyable_by_piston(blk) { return allow_destroy; }
    if is_push_only_by_piston(blk) { return extending; }
    return true;
}

// Reorders `to_push` when a newly traced line collides with an earlier entry (matches vanilla reorderListAtCollision).
fn reorder_push_at_collision(to_push: BlockPos[>..]&, added_count: i64, collision_idx: i64) {
    let total = to_push.len;
    if added_count <= 0 || added_count > total || collision_idx < 0 || collision_idx >= total - added_count { return; }
    let split = total - added_count;
    if split < 0 || split > total || collision_idx > split { return; }
    var head: BlockPos[>..] = [];
    var mid:  BlockPos[>..] = [];
    var tail: BlockPos[>..] = [];
    for p in to_push[..collision_idx] {
        head.push(p);
    }
    for p in to_push[split..total] {
        mid.push(p);
    }
    for p in to_push[collision_idx..split] {
        tail.push(p);
    }
    to_push.clear();
    for p in head { to_push.push(p); }
    for p in mid { to_push.push(p); }
    for p in tail { to_push.push(p); }
}

// Traces a line of blocks along `push_dir` starting at `(ox, oy, oz)` (pulling sticky blocks behind
// and pushing blocks ahead up to PISTON_PUSH_LIMIT).
fn add_block_line(
    w:          world::World&,
    px:         i32,
    py:         i32,
    pz:         i32,
    push_dir:   u8,
    ox:         i32,
    oy:         i32,
    oz:         i32,
    to_push:    BlockPos[>..]&,
    to_destroy: BlockPos[>..]&,
) -> bool {
    let start_blk = world::get_block(w, ox, oy, oz);
    if blocks::is_air_like(start_blk) { return true; }
    if !can_push_block_at(w, ox, oy, oz, false, true) { return true; }
    if ox == px && oy == py && oz == pz { return true; }
    if find_pos_in_list(to_push, ox, oy, oz) >= 0 { return true; }

    let dx = dir_dx(push_dir);
    let dy = dir_dy(push_dir);
    let dz = dir_dz(push_dir);

    // 1. Walk backwards along -push_dir while blocks adhere via slime/honey
    // Vanilla PistonStructureResolver.addBlockLine loops `while (isSticky(blockState))`
    // so a non-sticky block (e.g. stone) stops the backward pull chain and never pulls
    // another slime/honey block behind it, and stops if a block is already in `to_push`.
    var back_count: i32 = 1;
    var cur_blk = start_blk;
    if is_sticky_block(cur_blk) {
        while is_sticky_block(cur_blk) {
            let bx = ox - dx * back_count;
            let by = oy - dy * back_count;
            let bz = oz - dz * back_count;
            let prev_blk = cur_blk;
            cur_blk = world::get_block(w, bx, by, bz);
            if blocks::is_air_like(cur_blk) ||
               !can_stick_to_each_other(prev_blk, cur_blk) ||
               !can_push_block_at(w, bx, by, bz, false, false) ||
               (bx == px && by == py && bz == pz) ||
               find_pos_in_list(to_push, bx, by, bz) >= 0 {
                break;
            }
            back_count++;
            if back_count + to_push.len > PISTON_PUSH_LIMIT {
                return false;
            }
        }
    }

    // 2. Append backward-attached blocks + origin (farthest back first)
    var added: i64 = 0;
    var k = back_count - 1;
    while k >= 0 {
        let ax = ox - dx * k;
        let ay = oy - dy * k;
        let az = oz - dz * k;
        to_push.push(BlockPos { x: ax, y: ay, z: az });
        added++;
        k--;
    }

    // 3. Walk forwards along +push_dir pushing any blocks in the way
    var fwd: i32 = 1;
    while true {
        let fx = ox + dx * fwd;
        let fy = oy + dy * fwd;
        let fz = oz + dz * fwd;
        let col = find_pos_in_list(to_push, fx, fy, fz);
        if col >= 0 {
            reorder_push_at_collision(to_push, added, col);
            // Also check sticky branches of the newly added blocks before returning
            return true;
        }
        if fy < -64 || fy > 319 { return false; }
        let fblk = world::get_block(w, fx, fy, fz);
        if blocks::is_air_like(fblk) { return true; }
        if is_destroyable_by_piston(fblk) {
            add_unique_destroy(to_destroy, fx, fy, fz);
            return true;
        }
        if (fx == px && fy == py && fz == pz) || is_immovable_by_piston(fblk) {
            return false;
        }
        if to_push.len >= PISTON_PUSH_LIMIT {
            return false;
        }
        to_push.push(BlockPos { x: fx, y: fy, z: fz });
        added++;
        fwd++;
    }
    return true;
}

// Resolves all blocks to move (`to_push`) and break (`to_destroy`) for a piston at `(px, py, pz)`.
fn resolve_piston_structure(
    w:          world::World&,
    px:         i32,
    py:         i32,
    pz:         i32,
    facing:     u8,
    extending:  bool,
    to_push:    BlockPos[>..]&,
    to_destroy: BlockPos[>..]&,
) -> bool {
    to_push.clear();
    to_destroy.clear();

    let push_dir = if extending { facing } else { dir_opposite(facing) };
    let fdx = dir_dx(facing);
    let fdy = dir_dy(facing);
    let fdz = dir_dz(facing);
    let start_x = if extending { px + fdx } else { px + fdx * 2 };
    let start_y = if extending { py + fdy } else { py + fdy * 2 };
    let start_z = if extending { pz + fdz } else { pz + fdz * 2 };

    if start_y < -64 || start_y > 319 { return false; }
    let start_blk = world::get_block(w, start_x, start_y, start_z);
    if blocks::is_air_like(start_blk) { return true; }

    if is_destroyable_by_piston(start_blk) {
        if extending {
            add_unique_destroy(to_destroy, start_x, start_y, start_z);
            return true;
        }
        // Retracting sticky piston does NOT pull or destroy a destroyable block
        return false;
    }

    if !can_push_block_at(w, start_x, start_y, start_z, false, extending) {
        return false;
    }

    if !add_block_line(w, px, py, pz, push_dir, start_x, start_y, start_z, to_push, to_destroy) {
        return false;
    }

    // BFS expand lateral sticky branches from every slime/honey block in `to_push`.
    // Track expanded coordinates because `reorder_push_at_collision` may move newly
    // added blocks to indices earlier than `idx`.
    let opp_push = dir_opposite(push_dir);
    var expanded: BlockPos[>..] = [];
    var made_progress = true;
    while made_progress {
        made_progress = false;
        var idx: i64 = 0;
        while idx < to_push.len {
            let bp = to_push[idx];
            idx++;
            if find_pos_in_list(expanded, bp.x, bp.y, bp.z) >= 0 { continue; }
            expanded.push(bp);
            let blk = world::get_block(w, bp.x, bp.y, bp.z);
            if !is_sticky_block(blk) { continue; }

            let prev_len = to_push.len;
            for d in 6 {
                let dir = d as u8;
                if dir == push_dir || dir == opp_push { continue; }
                let nx = bp.x + dir_dx(dir);
                let ny = bp.y + dir_dy(dir);
                let nz = bp.z + dir_dz(dir);
                if nx == px && ny == py && nz == pz { continue; }
                if ny < -64 || ny > 319 { continue; }
                let nblk = world::get_block(w, nx, ny, nz);
                if blocks::is_air_like(nblk) { continue; }
                if !can_stick_to_each_other(blk, nblk) { continue; }
                if is_destroyable_by_piston(nblk) { continue; }
                if is_immovable_by_piston(nblk) { return false; }
                if !add_block_line(w, px, py, pz, push_dir, nx, ny, nz, to_push, to_destroy) {
                    return false;
                }
            }
            if to_push.len != prev_len {
                made_progress = true;
            }
        }
    }
    return true;
}

// --- B36 Pool Management -----------------------------------------------------------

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
) {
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
            return;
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
    } else if g_moving_pistons.len < MAX_MOVING_PISTONS {
        g_moving_pistons.push(entry);
    } else {
        g_moving_pistons[0] = entry;
    }
}

fn has_active_b36_for_piston(w: world::World&, dim: i32, px: i32, py: i32, pz: i32, extending: bool) -> bool {
    for &e in g_moving_pistons {
        if e.active && e.dim == dim && e.piston_x == px && e.piston_y == py &&
           e.piston_z == pz && e.extending == extending {
            // Guard against stale entries from a reset world
            if e.finish_tick <= w.age + 10 && e.finish_tick >= w.age {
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
                if dim == world::DIM_OVERWORLD {
                    let _ = notify_observers(w, e.x, e.y, e.z);
                }
            }
            any = true;
        }
    }
    return any;
}

// Scheduled tick handler for a single B36 (`minecraft:moving_piston`) block finishing its 2-tick lifecycle.
fn tick_moving_piston(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur = world::get_block_dim(w, dim, x, y, z);
    if !is_moving_piston(cur) { return false; }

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
    if idx < 0 || idx >= g_moving_pistons.len {
        world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        return true;
    }

    let e = g_moving_pistons[idx];
    if w.age < e.finish_tick && e.finish_tick <= w.age + 10 {
        world::schedule_tick(w, dim, x, y, z, e.finish_tick - w.age, world::TICK_KIND_REDSTONE, 0);
        return false;
    }

    g_moving_pistons[idx].active = false;
    world::set_block_dim(w, dim, x, y, z, e.moved_state);
    if dim == world::DIM_OVERWORLD {
        let _ = notify_observers(w, x, y, z);
    }
    return true;
}

// --- Quasi-Connectivity (QC) Power Query -------------------------------------------

// Vanilla Java 26.3 PistonBaseBlock.getNeighborSignal:
// 1) Any of the 5 faces of `(px, py, pz)` except `facing` is powered, OR
// 2) Quasi-connectivity: any of the 5 faces of `(px, py + 1, pz)` except DOWN is powered.
fn is_piston_powered(w: world::World&, px: i32, py: i32, pz: i32, facing: u8) -> bool {
    if get_power_into_component(w, px, py, pz, facing) > 0 {
        return true;
    }
    if get_power_into_component(w, px, py + 1, pz, DIR_DOWN) > 0 {
        return true;
    }
    return false;
}

// --- Piston Extension & Retraction (with B36 2-Tick Lifecycle) ---------------------

// Attempts to extend piston/sticky_piston at `(px, py, pz)`.
// Enforces 12-block push limit, immovable blocks, destroyable blocks, slime/honey adhesion,
// and 2-tick B36 (`moving_piston`) transition.
fn try_extend_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    let cur = world::get_block(w, px, py, pz);
    if !is_any_piston(cur) || get_prop_bool(cur, "extended") { return false; }

    // If a previous retraction B36 is still in flight for this piston, finish it first
    if has_active_b36_for_piston(w, world::DIM_OVERWORLD, px, py, pz, false) {
        let _ = finalize_piston_b36(w, world::DIM_OVERWORLD, px, py, pz, false, false, changed);
    }

    let f = get_facing(cur);
    if f == DIR_NONE { return false; }
    let dx = dir_dx(f);
    let dy = dir_dy(f);
    let dz = dir_dz(f);
    let sticky = is_sticky_piston(cur);

    var to_push:    BlockPos[>..] = [];
    var to_destroy: BlockPos[>..] = [];
    if !resolve_piston_structure(w, px, py, pz, f, true, to_push, to_destroy) {
        return false;
    }

    // Snapshot original states of all pushed blocks before mutating world
    let pslice: const BlockPos[:] = to_push;
    if pslice.len > 12 { return false; }
    var orig_states: u16[12] = [blocks::AIR; 12];
    for i in pslice.len {
        if i < 12 {
            orig_states[i] = world::get_block(w, pslice[i].x, pslice[i].y, pslice[i].z);
        }
    }

    // 1. Break all destroyable blocks (torches, flowers, wire, levers, buttons, etc.) to air
    for dp in to_destroy {
        world::set_block(w, dp.x, dp.y, dp.z, blocks::AIR);
        changed.push(ChangedBlock { x: dp.x, y: dp.y, z: dp.z, state: blocks::AIR });
        let _ = notify_observers(w, dp.x, dp.y, dp.z);
    }

    let b36_state, b36_ok = build_moving_piston_state(f, sticky);
    let finish_tick = w.age + PISTON_B36_TICKS;

    // 2. Clear source positions to air first (so vacated cells become air)
    for bp in pslice {
        world::set_block(w, bp.x, bp.y, bp.z, blocks::AIR);
        changed.push(ChangedBlock { x: bp.x, y: bp.y, z: bp.z, state: blocks::AIR });
        let _ = notify_observers(w, bp.x, bp.y, bp.z);
    }

    // 3. Place B36 (`moving_piston`) at each destination and schedule 2-tick completion
    for rev in pslice.len {
        let i = pslice.len - 1 - rev;
        if i < 0 || i >= pslice.len || i >= 12 { continue; }
        let dest_x = pslice[i].x + dx;
        let dest_y = pslice[i].y + dy;
        let dest_z = pslice[i].z + dz;
        let moved = orig_states[i];
        if b36_ok {
            world::set_block(w, dest_x, dest_y, dest_z, b36_state);
            changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: b36_state });
            register_moving_piston(world::DIM_OVERWORLD, dest_x, dest_y, dest_z, px, py, pz, moved, f, true, false, finish_tick);
            world::schedule_tick(w, world::DIM_OVERWORLD, dest_x, dest_y, dest_z, PISTON_B36_TICKS, world::TICK_KIND_REDSTONE, 1);
        } else {
            world::set_block(w, dest_x, dest_y, dest_z, moved);
            changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: moved });
        }
    }

    // 4. Place B36 for piston_head at `(px + dx, py + dy, pz + dz)`
    let hx = px + dx;
    let hy = py + dy;
    let hz = pz + dz;
    let head_id, hok = build_piston_head_state(f, sticky);
    if hok {
        if b36_ok {
            world::set_block(w, hx, hy, hz, b36_state);
            changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: b36_state });
            register_moving_piston(world::DIM_OVERWORLD, hx, hy, hz, px, py, pz, head_id, f, true, true, finish_tick);
            world::schedule_tick(w, world::DIM_OVERWORLD, hx, hy, hz, PISTON_B36_TICKS, world::TICK_KIND_REDSTONE, 1);
        } else {
            world::set_block(w, hx, hy, hz, head_id);
            changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: head_id });
        }
    }

    // 5. Mark piston base `extended=true`
    let ext_id, eok = set_bool_prop(cur, "extended", true);
    if eok {
        world::set_block(w, px, py, pz, ext_id);
        changed.push(ChangedBlock { x: px, y: py, z: pz, state: ext_id });
    }
    let _ = notify_observers(w, hx, hy, hz);
    return true;
}

// Retracts an extended piston/sticky_piston at `(px, py, pz)`.
// - On 1-tick / 2-game-tick pulse (extension B36 still active): spits out pushed block without pulling!
// - Otherwise: sticky piston resolves slime/honey structure and pulls via 2-tick B36 (ignoring PUSH_ONLY).
fn try_retract_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) -> bool {
    let cur = world::get_block(w, px, py, pz);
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

    // 1-tick / 2-game-tick pulse block spitting: extension B36 is still in flight!
    if has_active_b36_for_piston(w, world::DIM_OVERWORLD, px, py, pz, true) {
        let _ = finalize_piston_b36(w, world::DIM_OVERWORLD, px, py, pz, true, true, changed);
        if is_piston_head(world::get_block(w, hx, hy, hz)) {
            world::set_block(w, hx, hy, hz, blocks::AIR);
            changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: blocks::AIR });
        }
        let ret_id, rok = set_bool_prop(cur, "extended", false);
        if rok {
            world::set_block(w, px, py, pz, ret_id);
            changed.push(ChangedBlock { x: px, y: py, z: pz, state: ret_id });
        }
        let _ = notify_observers(w, hx, hy, hz);
        return true;
    }

    // Remove extended piston_head at `(hx, hy, hz)`
    if is_piston_head(world::get_block(w, hx, hy, hz)) {
        world::set_block(w, hx, hy, hz, blocks::AIR);
        changed.push(ChangedBlock { x: hx, y: hy, z: hz, state: blocks::AIR });
    }

    // Sticky piston pulls resolved structure (supports slime/honey adhesion, skips PUSH_ONLY & immovables)
    if sticky {
        var to_pull:    BlockPos[>..] = [];
        var to_destroy: BlockPos[>..] = [];
        if resolve_piston_structure(w, px, py, pz, f, false, to_pull, to_destroy) && to_pull.len > 0 && to_pull.len <= 12 {
            let pslice: const BlockPos[:] = to_pull;
            var orig_states: u16[12] = [blocks::AIR; 12];
            for i in pslice.len {
                if i < 12 {
                    orig_states[i] = world::get_block(w, pslice[i].x, pslice[i].y, pslice[i].z);
                }
            }

            // Destroy any destroyable blocks crushed by pulled slime/honey wings
            for dp in to_destroy {
                world::set_block(w, dp.x, dp.y, dp.z, blocks::AIR);
                changed.push(ChangedBlock { x: dp.x, y: dp.y, z: dp.z, state: blocks::AIR });
                let _ = notify_observers(w, dp.x, dp.y, dp.z);
            }

            // Clear old positions to air
            for bp in pslice {
                world::set_block(w, bp.x, bp.y, bp.z, blocks::AIR);
                changed.push(ChangedBlock { x: bp.x, y: bp.y, z: bp.z, state: blocks::AIR });
                let _ = notify_observers(w, bp.x, bp.y, bp.z);
            }

            let pull_dir = dir_opposite(f);
            let b36_state, b36_ok = build_moving_piston_state(pull_dir, sticky);
            let finish_tick = w.age + PISTON_B36_TICKS;

            for rev in pslice.len {
                let i = pslice.len - 1 - rev;
                if i < 0 || i >= pslice.len || i >= 12 { continue; }
                let dest_x = pslice[i].x - dx;
                let dest_y = pslice[i].y - dy;
                let dest_z = pslice[i].z - dz;
                let moved = orig_states[i];
                if b36_ok {
                    world::set_block(w, dest_x, dest_y, dest_z, b36_state);
                    changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: b36_state });
                    register_moving_piston(world::DIM_OVERWORLD, dest_x, dest_y, dest_z, px, py, pz, moved, pull_dir, false, false, finish_tick);
                    world::schedule_tick(w, world::DIM_OVERWORLD, dest_x, dest_y, dest_z, PISTON_B36_TICKS, world::TICK_KIND_REDSTONE, 1);
                } else {
                    world::set_block(w, dest_x, dest_y, dest_z, moved);
                    changed.push(ChangedBlock { x: dest_x, y: dest_y, z: dest_z, state: moved });
                }
            }
        }
    }

    let ret_id, rok = set_bool_prop(cur, "extended", false);
    if rok {
        world::set_block(w, px, py, pz, ret_id);
        changed.push(ChangedBlock { x: px, y: py, z: pz, state: ret_id });
    }
    let _ = notify_observers(w, hx, hy, hz);
    return true;
}

fn update_piston(w: world::World&, px: i32, py: i32, pz: i32, changed: ChangedBlock[>..]&) {
    let cur = world::get_block(w, px, py, pz);
    if !is_any_piston(cur) { return; }
    let f = get_facing(cur);
    let powered = is_piston_powered(w, px, py, pz, f);
    let extended = get_prop_bool(cur, "extended");
    if powered && !extended {
        let _ = try_extend_piston(w, px, py, pz, changed);
    } else if !powered && extended {
        let _ = try_retract_piston(w, px, py, pz, changed);
    }
}
