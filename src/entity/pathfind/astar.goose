// 3D A* pathfinder with NavProfile support and line-of-sight smoothing.
namespace pathfind;

import std;
import math;
import dictionary;
import gameplay.blocks;
import world.world;
import entity.pathfind.types;
import entity.pathfind.grid;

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
    var res = PathResult {};
    if sx == gx && sy == gy && sz == gz {
        res.found = true;
        res.nodes.push(Waypoint { x: sx, y: sy, z: sz });
        return res;
    }

    let budget = if max_nodes > 0 { max_nodes } else { MAX_EXPAND };
    sc.nodes.clear();
    sc.open.clear();
    sc.rev.clear();
    sc.raw.clear();
    var index = dictionary<PosKey, i32> {};
    index.reserve(if budget < 256 { budget as i64 } else { 256 });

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
    let _ = index.insert(PosKey { x: sx, y: sy, z: sz }, 0);
    heap_push(sc.open, sc.nodes, 0);

    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];

    var goal_idx: i32 = -1;
    var best_idx: i32 = 0;
    var best_h = start_h;

    while sc.open.len > 0 && res.expansions < budget {
        let cur_idx = heap_pop(sc.open, sc.nodes);
        sc.nodes[cur_idx].open = false;
        sc.nodes[cur_idx].closed = true;
        let cur = sc.nodes[cur_idx];
        res.expansions++;

        let h = heuristic(cur.x, cur.y, cur.z, gx, gy, gz);
        if h < best_h {
            best_h = h;
            best_idx = cur_idx;
        }
        if cur.x == gx && cur.y == gy && cur.z == gz {
            goal_idx = cur_idx;
            res.found = true;
            break;
        }

        for d in 4 {
            let nx = cur.x + dx4[d];
            let nz = cur.z + dz4[d];
            var found_y = false;
            var ny = cur.y;
            var step_cost: f32 = 1.0;

            // 1) Same level
            let c0, ok0 = cell_cost_and_walkable(w, nx, cur.y, nz, prof, nx == gx && cur.y == gy && nz == gz);
            if ok0 {
                ny = cur.y;
                step_cost = c0;
                found_y = true;
            }

            // 2) Step up up to prof.max_step_up (require headroom above current cell so mob doesn't clip ceilings)
            if !found_y {
                var up: i32 = 1;
                var headroom_ok = true;
                while up <= prof.max_step_up {
                    if !prof.can_fly && !is_passable_for_profile(world::get_block(w, cur.x, cur.y + 1 + up, cur.z), prof) {
                        headroom_ok = false;
                        break;
                    }
                    let cy = cur.y + up;
                    let cu, oku = cell_cost_and_walkable(w, nx, cy, nz, prof, nx == gx && cy == gy && nz == gz);
                    if oku {
                        ny = cy;
                        step_cost = cu + 0.5;
                        found_y = true;
                        break;
                    }
                    up++;
                }
                let _ = headroom_ok;
            }

            // 3) Step down up to prof.max_step_down (require passable entry column at cur.y/cur.y+1 so mob never phases through walls)
            if !found_y {
                let entry_ok = is_passable_for_profile(world::get_block(w, nx, cur.y, nz), prof)
                    && is_passable_for_profile(world::get_block(w, nx, cur.y + 1, nz), prof);
                if entry_ok {
                    var dn: i32 = 1;
                    while dn <= prof.max_step_down {
                        let cy = cur.y - dn;
                        if !is_passable_for_profile(world::get_block(w, nx, cy, nz), prof) {
                            break;
                        }
                        let cd, okd = cell_cost_and_walkable(w, nx, cy, nz, prof, nx == gx && cy == gy && nz == gz);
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
            let existing_ref = index.get(key);
            if existing_ref {
                let eidx = existing_ref;
                if sc.nodes[eidx].closed || ng >= sc.nodes[eidx].g_cost { continue; }
                sc.nodes[eidx].g_cost = ng;
                sc.nodes[eidx].f_cost = ng + heuristic(nx, ny, nz, gx, gy, gz);
                sc.nodes[eidx].parent = cur_idx;
                if sc.nodes[eidx].open && sc.nodes[eidx].heap_idx >= 0 {
                    heap_sift_up(sc.open, sc.nodes, sc.nodes[eidx].heap_idx);
                } else {
                    sc.nodes[eidx].open = true;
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
                let _ = index.insert(key, nidx);
                heap_push(sc.open, sc.nodes, nidx);
            }
        }

        // Flying, swimming, ladder/vine-climbing, and wall-climbing mobs can move vertically in place.
        let can_climb_here = blocks::is_climbable(world::get_block(w, cur.x, cur.y, cur.z))
            || blocks::is_climbable(world::get_block(w, cur.x, cur.y + 1, cur.z))
            || (prof.can_climb && has_adjacent_solid_wall(w, cur.x, cur.y, cur.z));
        if prof.can_fly || prof.can_swim || can_climb_here {
            let dy_vert: i32[2] = [1, -1];
            for v in 2 {
                let ny = cur.y + dy_vert[v];
                let cv, okv = cell_cost_and_walkable(w, cur.x, ny, cur.z, prof, cur.x == gx && ny == gy && cur.z == gz);
                if !okv { continue; }
                let ng = cur.g_cost + cv + 0.25;
                let key = PosKey { x: cur.x, y: ny, z: cur.z };
                let existing_ref = index.get(key);
                if existing_ref {
                    let eidx = existing_ref;
                    if sc.nodes[eidx].closed || ng >= sc.nodes[eidx].g_cost { continue; }
                    sc.nodes[eidx].g_cost = ng;
                    sc.nodes[eidx].f_cost = ng + heuristic(cur.x, ny, cur.z, gx, gy, gz);
                    sc.nodes[eidx].parent = cur_idx;
                    if sc.nodes[eidx].open && sc.nodes[eidx].heap_idx >= 0 {
                        heap_sift_up(sc.open, sc.nodes, sc.nodes[eidx].heap_idx);
                    } else {
                        sc.nodes[eidx].open = true;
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
                    let _ = index.insert(key, nidx);
                    heap_push(sc.open, sc.nodes, nidx);
                }
            }
        }
    }

    if !res.found && res.expansions >= budget {
        res.budget_hit = true;
    }

    var trace = if goal_idx >= 0 { goal_idx } else { best_idx };
    while trace >= 0 {
        let n = sc.nodes[trace];
        sc.rev.push(Waypoint { x: n.x, y: n.y, z: n.z });
        trace = n.parent;
    }
    var i = sc.rev.len;
    while i > 0 {
        i--;
        sc.raw.push(sc.rev[i]);
    }
    res.nodes = smooth_path_los(w, sc.raw, prof);
    return res;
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
    var sc = AStarScratch {};
    return find_path_with_scratch(w, sx, sy, sz, gx, gy, gz, max_nodes, prof, sc);
}

// Backwards-compatible A* entry point using default land profile + LOS smoothing.
fn find_path(w: world::World&, sx: i32, sy: i32, sz: i32, gx: i32, gy: i32, gz: i32, max_nodes: i32) -> Waypoint[>..] {
    let res = find_path_with_profile(w, sx, sy, sz, gx, gy, gz, max_nodes, default_land_profile());
    return copy(res.nodes);
}
