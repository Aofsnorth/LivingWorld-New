// Binary Min-Heap A* Pathfinder O(N log N) with terrain malus weights.
namespace pathfind;

import std;
import math;
import gameplay.blocks;
import world.world;

struct Waypoint {
    x: i32,
    y: i32,
    z: i32,
}

struct AStarNode {
    x:      i32,
    y:      i32,
    z:      i32,
    g_cost: f32,
    f_cost: f32,
    parent: i32, // index into closed/nodes array, -1 for start
}

fn heuristic(x1: i32, y1: i32, z1: i32, x2: i32, y2: i32, z2: i32) -> f32 {
    let dx = abs(x1 - x2) as f32;
    let dy = abs(y1 - y2) as f32;
    let dz = abs(z1 - z2) as f32;
    return dx + dy + dz;
}

fn terrain_malus(w: world::World&, x: i32, y: i32, z: i32) -> f32, bool {
    let feet = world::get_block(w, x, y, z);
    let head = world::get_block(w, x, y + 1, z);
    let below = world::get_block(w, x, y - 1, z);

    if blocks::is_solid(feet) || blocks::is_solid(head) { return 0.0, false; }
    if feet == blocks::LAVA || below == blocks::LAVA { return 0.0, false; }
    if !blocks::is_solid(below) && below != blocks::WATER { return 0.0, false; }
    if feet == blocks::WATER || below == blocks::WATER { return 4.0, true; }
    return 1.0, true;
}

fn heap_push(heap: i32[>..<]&, nodes: AStarNode[>..]&, node_idx: i32) {
    heap.push(node_idx);
    var i = heap.len - 1;
    while i > 0 {
        let p = (i - 1) / 2;
        if nodes[heap[i]].f_cost < nodes[heap[p]].f_cost {
            let tmp = heap[i];
            heap[i] = heap[p];
            heap[p] = tmp;
            i = p;
        } else {
            break;
        }
    }
}

fn heap_pop(heap: i32[>..<]&, nodes: AStarNode[>..]&) -> i32 {
    let top = heap[0];
    let last = heap.pop();
    if heap.len > 0 {
        heap[0] = last;
        var i: i64 = 0;
        while true {
            let l = i * 2 + 1;
            let r = i * 2 + 2;
            var smallest = i;
            if l < heap.len && nodes[heap[l]].f_cost < nodes[heap[smallest]].f_cost { smallest = l; }
            if r < heap.len && nodes[heap[r]].f_cost < nodes[heap[smallest]].f_cost { smallest = r; }
            if smallest == i { break; }
            let tmp = heap[i];
            heap[i] = heap[smallest];
            heap[smallest] = tmp;
            i = smallest;
        }
    }
    return top;
}

fn find_path(w: world::World&, sx: i32, sy: i32, sz: i32, gx: i32, gy: i32, gz: i32, max_nodes: i32) -> Waypoint[>..] {
    var result: Waypoint[>..]  = [];
    var nodes:  AStarNode[>..] = [];
    var open:   i32[>..<]      = [];

    nodes.push(AStarNode {
        x:      sx,
        y:      sy,
        z:      sz,
        g_cost: 0.0,
        f_cost: heuristic(sx, sy, sz, gx, gy, gz),
        parent: -1,
    });
    heap_push(open, nodes, 0);

    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];
    let dy3: i32[3] = [0, 1, -1];

    var goal_idx: i32 = -1;
    var best_idx: i32 = 0;
    var best_h = heuristic(sx, sy, sz, gx, gy, gz);

    var expanded: i32 = 0;
    while open.len > 0 && expanded < max_nodes {
        let cur_idx = heap_pop(open, nodes);
        let cur = nodes[cur_idx];
        expanded++;

        let h = heuristic(cur.x, cur.y, cur.z, gx, gy, gz);
        if h < best_h {
            best_h = h;
            best_idx = cur_idx;
        }
        if cur.x == gx && cur.y == gy && cur.z == gz {
            goal_idx = cur_idx;
            break;
        }

        for d in 4 {
            let nx = cur.x + dx4[d];
            let nz = cur.z + dz4[d];
            for step in 3 {
                let ny = cur.y + dy3[step];
                let step_cost, walkable = terrain_malus(w, nx, ny, nz);
                if !walkable { continue; }

                // Check if already visited with better or equal g_cost
                let ng = cur.g_cost + step_cost + (if dy3[step] != 0 { 0.5 } else { 0.0 });
                var skip = false;
                for existing in nodes {
                    if existing.x == nx && existing.y == ny && existing.z == nz && existing.g_cost <= ng {
                        skip = true;
                        break;
                    }
                }
                if skip { continue; }

                let nidx = nodes.len as i32;
                nodes.push(AStarNode {
                    x:      nx,
                    y:      ny,
                    z:      nz,
                    g_cost: ng,
                    f_cost: ng + heuristic(nx, ny, nz, gx, gy, gz),
                    parent: cur_idx,
                });
                heap_push(open, nodes, nidx);
                break; // found valid y for this (nx, nz)
            }
        }
    }

    // Reconstruct path backwards then reverse
    var rev: Waypoint[>..] = [];
    var trace = if goal_idx >= 0 { goal_idx } else { best_idx };
    while trace >= 0 {
        let n = nodes[trace];
        rev.push(Waypoint { x: n.x, y: n.y, z: n.z });
        trace = n.parent;
    }
    var i = rev.len;
    while i > 0 {
        i--;
        result.push(rev[i]);
    }
    return result;
}
