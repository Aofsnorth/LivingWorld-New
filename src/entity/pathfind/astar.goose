// 3D A* pathfinder with NavProfile support and line-of-sight smoothing.
//
// Invariants:
// - `find_path_into_scratch` clears all `AStarScratch` buffers on entry and writes the resulting
//   smoothed waypoint sequence into `sc.smoothed`.
// - Terminates within `budget` node expansions (falling back to the closest explored node when
//   `budget_hit == true`), enforcing `prof.max_step_up` headroom checks for non-flying profiles.
namespace pathfind;

import std;
import math;
import dictionary;
import gameplay.blocks;
import world.world;
import entity.pathfind.types;
import entity.pathfind.grid;

// Zero-allocation 3D A* pathfinder: writes final smoothed waypoints directly into sc.smoothed.
// Returns (found, expansions, budget_hit).
fn find_path_into_scratch_dim(
    w:         world::World&,
    dim:       i32,
    sx:        i32,
    sy:        i32,
    sz:        i32,
    gx:        i32,
    gy:        i32,
    gz:        i32,
    max_nodes: i32,
    prof:      NavProfile,
    sc:        AStarScratch&,
) -> bool, i32, bool {
    sc.nodes.clear();
    sc.open.clear();
    sc.rev.clear();
    sc.raw.clear();
    sc.los.clear();
    sc.smoothed.clear();
    sc.index.clear();

    if sx == gx && sy == gy && sz == gz {
        sc.smoothed.push(Waypoint { x: sx, y: sy, z: sz });
        return true, 0, false;
    }

    const MAX_CALLER_BUDGET: i32 = 4096;
    let raw_budget = if max_nodes > 0 { max_nodes } else { MAX_EXPAND };
    let budget = if raw_budget > MAX_CALLER_BUDGET { MAX_CALLER_BUDGET } else { raw_budget };
    let min_y = if dim == world::DIM_OVERWORLD { -64 } else { 0 };
    let max_y = if dim == world::DIM_NETHER { 127 } else if dim == world::DIM_END { 255 } else { 319 };
    if sc.index.slots.len == 0 {
        sc.index.reserve(if budget < 256 { budget as i64 } else { 256 });
    }

    let start_h = heuristic(sx, sy, sz, gx, gy, gz);
    sc.nodes.push(AStarNode {
        x:        sx,
        y:        sy,
        z:        sz,
        g_cost:   0.0,
        f_cost:   start_h,
        parent:   -1,
        open:     true,
        closed:   false,
        heap_idx: -1,
    });
    let _ = sc.index.insert(PosKey { x: sx, y: sy, z: sz }, 0);
    heap_push(sc.open, sc.nodes, 0);

    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];

    var found = false;
    var expansions: i32 = 0;
    var budget_hit = false;
    var goal_idx: i32 = -1;
    var best_idx: i32 = 0;
    var best_h = start_h;

    while sc.open.len > 0 && expansions < budget {
        let cur_idx = heap_pop(sc.open, sc.nodes);
        if cur_idx < 0 || cur_idx >= sc.nodes.len { break; }
        sc.nodes[cur_idx].open = false;
        sc.nodes[cur_idx].closed = true;
        let cur = sc.nodes[cur_idx];
        expansions++;

        let h = heuristic(cur.x, cur.y, cur.z, gx, gy, gz);
        if h < best_h {
            best_h = h;
            best_idx = cur_idx;
        }
        if cur.x == gx && cur.y == gy && cur.z == gz {
            goal_idx = cur_idx;
            found = true;
            break;
        }

        for d in 4 {
            let nx = cur.x + dx4[d];
            let nz = cur.z + dz4[d];
            var found_y = false;
            var ny = cur.y;
            var step_cost: f32 = 1.0;

            // 1) Same level
            let c0, ok0 = cell_cost_and_walkable_dim(w, dim, nx, cur.y, nz, prof, nx == gx && cur.y == gy && nz == gz);
            if ok0 {
                ny = cur.y;
                step_cost = c0;
                found_y = true;
            }

            // 2) Step up up to prof.max_step_up (require safe, passable headroom above current cell)
            if !found_y {
                var up: i32 = 1;
                while up <= prof.max_step_up {
                    let head_blk = world::get_block_dim(w, dim, cur.x, cur.y + 1 + up, cur.z);
                    if !prof.can_fly && (!is_passable_for_profile(head_blk, prof) || block_malus(head_blk, prof) >= MALUS_BLOCKED) {
                        break;
                    }
                    let cy = cur.y + up;
                    let cu, oku = cell_cost_and_walkable_dim(w, dim, nx, cy, nz, prof, nx == gx && cy == gy && nz == gz);
                    if oku {
                        ny = cy;
                        step_cost = cu + 0.5;
                        found_y = true;
                        break;
                    }
                    up++;
                }
            }

            // 3) Step down up to prof.max_step_down (require passable, non-lethal entry column so mob never phases through walls or hazards)
            if !found_y {
                let entry_feet = world::get_block_dim(w, dim, nx, cur.y, nz);
                let entry_head = world::get_block_dim(w, dim, nx, cur.y + 1, nz);
                let entry_ok = is_passable_for_profile(entry_feet, prof)
                    && is_passable_for_profile(entry_head, prof)
                    && block_malus(entry_feet, prof) < MALUS_BLOCKED
                    && block_malus(entry_head, prof) < MALUS_BLOCKED;
                if entry_ok {
                    var dn: i32 = 1;
                    while dn <= prof.max_step_down {
                        let cy = cur.y - dn;
                        let drop_blk = world::get_block_dim(w, dim, nx, cy, nz);
                        if !is_passable_for_profile(drop_blk, prof) || block_malus(drop_blk, prof) >= MALUS_BLOCKED {
                            break;
                        }
                        let cd, okd = cell_cost_and_walkable_dim(w, dim, nx, cy, nz, prof, nx == gx && cy == gy && nz == gz);
                        if okd {
                            ny = cy;
                            step_cost = cd + 0.5;
                            found_y = true;
                            break;
                        }
                        dn++;
                    }
                }
            }

            if !found_y { continue; }

            let ng = cur.g_cost + step_cost;
            let key = PosKey { x: nx, y: ny, z: nz };
            var has_existing = false;
            var eidx: i32 = -1;
            let existing_ref = sc.index.get(key);
            if existing_ref {
                has_existing = true;
                eidx = existing_ref;
            }
            if has_existing {
                let ei = eidx as i64;
                if ei < 0 || ei >= sc.nodes.len { continue; }
                if sc.nodes[ei].closed || ng >= sc.nodes[ei].g_cost { continue; }
                sc.nodes[ei].g_cost = ng;
                sc.nodes[ei].f_cost = ng + heuristic(nx, ny, nz, gx, gy, gz);
                sc.nodes[ei].parent = cur_idx;
                let was_open = sc.nodes[ei].open;
                let hidx = sc.nodes[ei].heap_idx;
                if was_open && hidx >= 0 {
                    heap_sift_up(sc.open, sc.nodes, hidx);
                } else {
                    sc.nodes[ei].open = true;
                    heap_push(sc.open, sc.nodes, eidx);
                }
            } else {
                let nidx = sc.nodes.len as i32;
                sc.nodes.push(AStarNode {
                    x:        nx,
                    y:        ny,
                    z:        nz,
                    g_cost:   ng,
                    f_cost:   ng + heuristic(nx, ny, nz, gx, gy, gz),
                    parent:   cur_idx,
                    open:     true,
                    closed:   false,
                    heap_idx: -1,
                });
                let _ = sc.index.insert(key, nidx);
                heap_push(sc.open, sc.nodes, nidx);
            }
        }

        // Flying, swimming, ladder/vine-climbing, and wall-climbing mobs can move vertically in place.
        let can_climb_here = blocks::is_climbable(world::get_block_dim(w, dim, cur.x, cur.y, cur.z))
            || blocks::is_climbable(world::get_block_dim(w, dim, cur.x, cur.y + 1, cur.z))
            || (prof.can_climb && has_adjacent_solid_wall_dim(w, dim, cur.x, cur.y, cur.z));
        if prof.can_fly || prof.can_swim || can_climb_here {
            let dy_vert: i32[2] = [1, -1];
            for v in 2 {
                let ny = cur.y + dy_vert[v];
                if ny < min_y || ny > max_y { continue; }
                let cv, okv = cell_cost_and_walkable_dim(w, dim, cur.x, ny, cur.z, prof, cur.x == gx && ny == gy && cur.z == gz);
                if !okv { continue; }
                let ng = cur.g_cost + cv + 0.25;
                let key = PosKey { x: cur.x, y: ny, z: cur.z };
                var has_existing = false;
                var eidx: i32 = -1;
                let existing_ref = sc.index.get(key);
                if existing_ref {
                    has_existing = true;
                    eidx = existing_ref;
                }
                if has_existing {
                    let ei = eidx as i64;
                    if ei < 0 || ei >= sc.nodes.len { continue; }
                    if sc.nodes[ei].closed || ng >= sc.nodes[ei].g_cost { continue; }
                    sc.nodes[ei].g_cost = ng;
                    sc.nodes[ei].f_cost = ng + heuristic(cur.x, ny, cur.z, gx, gy, gz);
                    sc.nodes[ei].parent = cur_idx;
                    let was_open = sc.nodes[ei].open;
                    let hidx = sc.nodes[ei].heap_idx;
                    if was_open && hidx >= 0 {
                        heap_sift_up(sc.open, sc.nodes, hidx);
                    } else {
                        sc.nodes[ei].open = true;
                        heap_push(sc.open, sc.nodes, eidx);
                    }
                } else {
                    let nidx = sc.nodes.len as i32;
                    sc.nodes.push(AStarNode {
                        x:        cur.x,
                        y:        ny,
                        z:        cur.z,
                        g_cost:   ng,
                        f_cost:   ng + heuristic(cur.x, ny, cur.z, gx, gy, gz),
                        parent:   cur_idx,
                        open:     true,
                        closed:   false,
                        heap_idx: -1,
                    });
                    let _ = sc.index.insert(key, nidx);
                    heap_push(sc.open, sc.nodes, nidx);
                }
            }
        }
    }

    if !found && expansions >= budget {
        budget_hit = true;
    }

    var trace:       i64 = if goal_idx >= 0 { goal_idx } else { best_idx };
    var trace_steps: i64 = 0;
    let trace_limit = sc.nodes.len;
    while trace >= 0 && trace < sc.nodes.len && trace_steps < trace_limit {
        let n = sc.nodes[trace];
        sc.rev.push(Waypoint { x: n.x, y: n.y, z: n.z });
        trace = n.parent;
        trace_steps++;
    }
    var i = sc.rev.len;
    while i > 0 {
        i--;
        sc.raw.push(sc.rev[i]);
    }
    smooth_path_los_into_dim(w, dim, sc.raw, prof, sc.los, sc.smoothed);
    return found, expansions, budget_hit;
}

fn find_path_into_scratch(
    w:         world::World&,
    sx:        i32,
    sy:        i32,
    sz:        i32,
    gx:        i32,
    gy:        i32,
    gz:        i32,
    max_nodes: i32,
    prof:      NavProfile,
    sc:        AStarScratch&,
) -> bool, i32, bool {
    return find_path_into_scratch_dim(w, world::DIM_OVERWORLD, sx, sy, sz, gx, gy, gz, max_nodes, prof, sc);
}

fn find_path_with_scratch_dim(
    w:         world::World&,
    dim:       i32,
    sx:        i32,
    sy:        i32,
    sz:        i32,
    gx:        i32,
    gy:        i32,
    gz:        i32,
    max_nodes: i32,
    prof:      NavProfile,
    sc:        AStarScratch&,
) -> PathResult {
    let found, expansions, budget_hit = find_path_into_scratch_dim(w, dim, sx, sy, sz, gx, gy, gz, max_nodes, prof, sc);
    var res = PathResult { found: found, expansions: expansions, budget_hit: budget_hit };
    for wp in sc.smoothed {
        res.nodes.push(wp);
    }
    return res;
}

fn find_path_with_scratch(
    w:         world::World&,
    sx:        i32,
    sy:        i32,
    sz:        i32,
    gx:        i32,
    gy:        i32,
    gz:        i32,
    max_nodes: i32,
    prof:      NavProfile,
    sc:        AStarScratch&,
) -> PathResult {
    return find_path_with_scratch_dim(w, world::DIM_OVERWORLD, sx, sy, sz, gx, gy, gz, max_nodes, prof, sc);
}

fn find_path_with_profile_dim(
    w:         world::World&,
    dim:       i32,
    sx:        i32,
    sy:        i32,
    sz:        i32,
    gx:        i32,
    gy:        i32,
    gz:        i32,
    max_nodes: i32,
    prof:      NavProfile,
) -> PathResult {
    var sc = AStarScratch {};
    return find_path_with_scratch_dim(w, dim, sx, sy, sz, gx, gy, gz, max_nodes, prof, sc);
}

fn find_path_with_profile(
    w:         world::World&,
    sx:        i32,
    sy:        i32,
    sz:        i32,
    gx:        i32,
    gy:        i32,
    gz:        i32,
    max_nodes: i32,
    prof:      NavProfile,
) -> PathResult {
    return find_path_with_profile_dim(w, world::DIM_OVERWORLD, sx, sy, sz, gx, gy, gz, max_nodes, prof);
}

fn find_path_dim(w: world::World&, dim: i32, sx: i32, sy: i32, sz: i32, gx: i32, gy: i32, gz: i32, max_nodes: i32) -> Waypoint[>..] {
    let res = find_path_with_profile_dim(w, dim, sx, sy, sz, gx, gy, gz, max_nodes, default_land_profile());
    return copy(res.nodes);
}

// Backwards-compatible A* entry point using default land profile + LOS smoothing.
fn find_path(w: world::World&, sx: i32, sy: i32, sz: i32, gx: i32, gy: i32, gz: i32, max_nodes: i32) -> Waypoint[>..] {
    return find_path_dim(w, world::DIM_OVERWORLD, sx, sy, sz, gx, gy, gz, max_nodes);
}
