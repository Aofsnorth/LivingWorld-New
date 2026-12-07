// 3D A* pathfinder with NavProfile support and line-of-sight smoothing.
//
// Invariants:
// - `find_path_into_scratch` clears all `AStarScratch` buffers on entry and writes the resulting
//   smoothed waypoint sequence into `sc.smoothed`.
// - Terminates within `budget` node expansions (falling back to the closest explored node when
//   `budget_hit == true`), enforcing `prof.max_step_up` headroom checks across all profiles.
namespace pathfind;

import std;
import math;
import dictionary;
import gameplay.blocks;
import world.world;
import entity.pathfind.types;
import entity.pathfind.grid;

const PFAS_MIN_COORD: i64 = -2147483647;
const PFAS_MAX_COORD: i64 = 2147483646;

fn pfas_relax_neighbor(
    sc:        AStarScratch&,
    nx:        i32,
    ny:        i32,
    nz:        i32,
    gx:        i32,
    gy:        i32,
    gz:        i32,
    cur_idx:   i32,
    cur_g:     f32,
    step_cost: f32,
) {
    if !is_finite(step_cost) { return; }
    let safe_step: f32 = if step_cost < 0.01 { 0.01 } else { step_cost };
    let ng = cur_g + safe_step;
    if !is_finite(ng) { return; }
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
        if ei < 0 || ei >= sc.nodes.len { return; }
        if sc.nodes[ei].closed || ng >= sc.nodes[ei].g_cost { return; }
        sc.nodes[ei].g_cost = ng;
        sc.nodes[ei].f_cost = ng + heuristic(nx, ny, nz, gx, gy, gz);
        sc.nodes[ei].parent = cur_idx;
        let was_open = sc.nodes[ei].open;
        let hidx = sc.nodes[ei].heap_idx;
        if was_open && hidx >= 0 && hidx < sc.open.len && sc.open[hidx] == eidx {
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
        if sc.nodes[cur_idx].closed { continue; }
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
            let nx64 = (cur.x as i64) + dx4[d];
            let nz64 = (cur.z as i64) + dz4[d];
            if nx64 < PFAS_MIN_COORD || nx64 > PFAS_MAX_COORD || nz64 < PFAS_MIN_COORD || nz64 > PFAS_MAX_COORD {
                continue;
            }
            let nx = nx64 as i32;
            let nz = nz64 as i32;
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
                var up:         i32 = 1;
                var head_malus: f32 = 0.0;
                while up <= prof.max_step_up {
                    let cy64 = (cur.y as i64) + up;
                    if cy64 > max_y { break; }
                    let head_y = (cy64 + 1) as i32;
                    let head_blk = world::get_block_dim(w, dim, cur.x, head_y, cur.z);
                    let hm = block_malus(head_blk, prof);
                    if !is_passable_for_profile(head_blk, prof) || hm >= MALUS_BLOCKED {
                        break;
                    }
                    if hm > head_malus { head_malus = hm; }
                    let cy = cy64 as i32;
                    let cu, oku = cell_cost_and_walkable_dim(w, dim, nx, cy, nz, prof, nx == gx && cy == gy && nz == gz);
                    if oku {
                        let base_cost = if 1.0 + head_malus > cu { 1.0 + head_malus } else { cu };
                        ny = cy;
                        step_cost = base_cost + 0.5;
                        found_y = true;
                        break;
                    }
                    up++;
                }
            }

            // 3) Step down up to prof.max_step_down (require passable, non-lethal entry column so mob never phases through walls or hazards)
            if !found_y {
                let entry_feet = world::get_block_dim(w, dim, nx, cur.y, nz);
                let entry_head = if cur.y < max_y { world::get_block_dim(w, dim, nx, cur.y + 1, nz) } else { blocks::AIR };
                let ef_malus = block_malus(entry_feet, prof);
                let eh_malus = block_malus(entry_head, prof);
                let entry_ok = is_passable_for_profile(entry_feet, prof)
                    && is_passable_for_profile(entry_head, prof)
                    && ef_malus < MALUS_BLOCKED
                    && eh_malus < MALUS_BLOCKED;
                if entry_ok {
                    var drop_malus = if ef_malus > eh_malus { ef_malus } else { eh_malus };
                    var dn: i32 = 1;
                    while dn <= prof.max_step_down {
                        let cy64 = (cur.y as i64) - dn;
                        if cy64 < min_y { break; }
                        let cy = cy64 as i32;
                        let drop_blk = world::get_block_dim(w, dim, nx, cy, nz);
                        let dm = block_malus(drop_blk, prof);
                        if !is_passable_for_profile(drop_blk, prof) || dm >= MALUS_BLOCKED {
                            break;
                        }
                        if dm > drop_malus { drop_malus = dm; }
                        let cd, okd = cell_cost_and_walkable_dim(w, dim, nx, cy, nz, prof, nx == gx && cy == gy && nz == gz);
                        if okd {
                            let base_cost = if 1.0 + drop_malus > cd { 1.0 + drop_malus } else { cd };
                            ny = cy;
                            step_cost = base_cost + 0.5;
                            found_y = true;
                            break;
                        }
                        dn++;
                    }
                }
            }

            if !found_y { continue; }
            pfas_relax_neighbor(sc, nx, ny, nz, gx, gy, gz, cur_idx, cur.g_cost, step_cost);
        }

        // Flying, swimming (in water), ladder/vine-climbing, and wall-climbing mobs can move vertically in place.
        let cur_feet = world::get_block_dim(w, dim, cur.x, cur.y, cur.z);
        let cur_head = if cur.y < max_y { world::get_block_dim(w, dim, cur.x, cur.y + 1, cur.z) } else { blocks::AIR };
        let cur_below = if cur.y > min_y { world::get_block_dim(w, dim, cur.x, cur.y - 1, cur.z) } else { blocks::AIR };
        let climb_at_cur = blocks::is_climbable(cur_feet)
            || blocks::is_climbable(cur_head)
            || (prof.can_climb && has_adjacent_solid_wall_dim(w, dim, cur.x, cur.y, cur.z));
        let swim_up = prof.can_swim
            && (blocks::is_water(cur_feet)
                || blocks::is_water(cur_head)
                || blocks::is_waterlogged(cur_feet)
                || blocks::is_waterlogged(cur_head));
        let swim_down = prof.can_swim
            && (blocks::is_water(cur_feet)
                || blocks::is_water(cur_below)
                || blocks::is_waterlogged(cur_feet)
                || blocks::is_waterlogged(cur_below));
        let can_vert_up = prof.can_fly || swim_up || climb_at_cur;
        let can_vert_down = prof.can_fly || swim_down || climb_at_cur || blocks::is_climbable(cur_below);
        if can_vert_up || can_vert_down {
            let dy_vert: i32[2] = [1, -1];
            for v in 2 {
                if v == 0 && !can_vert_up { continue; }
                if v == 1 && !can_vert_down { continue; }
                let ny64 = (cur.y as i64) + dy_vert[v];
                if ny64 < min_y || ny64 > max_y { continue; }
                let ny = ny64 as i32;
                let cv, okv = cell_cost_and_walkable_dim(w, dim, cur.x, ny, cur.z, prof, cur.x == gx && ny == gy && cur.z == gz);
                if !okv { continue; }
                pfas_relax_neighbor(sc, cur.x, ny, cur.z, gx, gy, gz, cur_idx, cur.g_cost, cv + 0.25);
            }
        }
    }

    if !found && expansions >= budget && sc.open.len > 0 {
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
