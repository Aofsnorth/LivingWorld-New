// Pathfinding walkability, terrain malus, binary min-heap, and LOS path smoothing.
namespace pathfind;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.pathfind.types;

fn is_door_block(id: u16) -> bool {
    if id == blocks::AIR { return false; }
    let nm = blocks::props(id).name;
    if nm == "minecraft:iron_door" || nm == "iron_door" { return false; }
    return ends_with(nm, "_door");
}

fn is_passable_for_profile(id: u16, prof: NavProfile) -> bool {
    if !blocks::is_solid(id) { return true; }
    if prof.can_open_doors && is_door_block(id) { return true; }
    return false;
}

fn block_malus(id: u16, prof: NavProfile) -> f32 {
    if blocks::is_lava(id) { return prof.lava_malus; }
    if blocks::is_water(id) { return prof.water_malus; }
    if id == blocks::CACTUS { return prof.cactus_malus; }
    return 0.0;
}

fn cell_cost_and_walkable(w: world::World&, x: i32, y: i32, z: i32, prof: NavProfile, is_goal: bool) -> f32, bool {
    let feet = world::get_block(w, x, y, z);
    let head = world::get_block(w, x, y + 1, z);
    let below = world::get_block(w, x, y - 1, z);

    if !is_passable_for_profile(feet, prof) || !is_passable_for_profile(head, prof) {
        return 0.0, false;
    }
    if !prof.can_fly {
        if !blocks::is_solid(below) && !blocks::is_water(below) && !(blocks::is_lava(below) && prof.lava_malus < MALUS_BLOCKED) {
            // Allow swimming through open water columns for aquatic mobs.
            if !(prof.can_swim && blocks::is_water(feet)) {
                return 0.0, false;
            }
        }
    }

    var malus: f32 = 0.0;
    if !is_goal {
        let mf = block_malus(feet, prof);
        let mb = block_malus(below, prof);
        let m = if mf > mb { mf } else { mb };
        if m >= MALUS_BLOCKED { return 0.0, false; }
        malus = m;
    }
    return 1.0 + malus, true;
}

// Backwards-compatible terrain check using default land profile.
fn terrain_malus(w: world::World&, x: i32, y: i32, z: i32) -> f32, bool {
    return cell_cost_and_walkable(w, x, y, z, default_land_profile(), false);
}

fn heuristic(x1: i32, y1: i32, z1: i32, x2: i32, y2: i32, z2: i32) -> f32 {
    let dx = abs((x1 as i64) - x2) as f32;
    let dy = abs((y1 as i64) - y2) as f32;
    let dz = abs((z1 as i64) - z2) as f32;
    return dx + dy + dz;
}

// Prefer lower f_cost; tie-break by larger g_cost (closer to goal) matching Go aNodeLess.
fn node_less(a: AStarNode, b: AStarNode) -> bool {
    if a.f_cost != b.f_cost { return a.f_cost < b.f_cost; }
    return a.g_cost > b.g_cost;
}

fn heap_sift_up(heap: i32[>..<]&, nodes: AStarNode[>..<]&, start_pos: i64) {
    var i = start_pos;
    while i > 0 {
        let p = (i - 1) / 2;
        if node_less(nodes[heap[i]], nodes[heap[p]]) {
            let tmp = heap[i];
            heap[i] = heap[p];
            heap[p] = tmp;
            nodes[heap[i]].heap_idx = i as i32;
            nodes[heap[p]].heap_idx = p as i32;
            i = p;
        } else {
            break;
        }
    }
}

fn heap_push(heap: i32[>..<]&, nodes: AStarNode[>..<]&, node_idx: i32) {
    let pos = heap.len;
    heap.push(node_idx);
    nodes[node_idx].heap_idx = pos as i32;
    heap_sift_up(heap, nodes, pos);
}

fn heap_pop(heap: i32[>..<]&, nodes: AStarNode[>..<]&) -> i32 {
    let top = heap[0];
    let last = heap.pop();
    nodes[top].heap_idx = -1;
    if heap.len > 0 {
        heap[0] = last;
        nodes[last].heap_idx = 0;
        var i: i64 = 0;
        while true {
            let l = i * 2 + 1;
            let r = i * 2 + 2;
            var smallest = i;
            if l < heap.len && node_less(nodes[heap[l]], nodes[heap[smallest]]) { smallest = l; }
            if r < heap.len && node_less(nodes[heap[r]], nodes[heap[smallest]]) { smallest = r; }
            if smallest == i { break; }
            let tmp = heap[i];
            heap[i] = heap[smallest];
            heap[smallest] = tmp;
            nodes[heap[i]].heap_idx = i as i32;
            nodes[heap[smallest]].heap_idx = smallest as i32;
            i = smallest;
        }
    }
    return top;
}

// Collinear waypoint pruning (1:1 with Go smoothPath).
fn smooth_path_collinear(in_path: const Waypoint[:]) -> Waypoint[>..] {
    var out: Waypoint[>..] = [];
    if in_path.len <= 2 {
        for p in in_path { out.push(p); }
        return out;
    }
    out.push(in_path[0]);
    for i in 1..in_path.len - 1 {
        let a = in_path[i - 1];
        let b = in_path[i];
        let c = in_path[i + 1];
        let dx1 = b.x - a.x;
        let dy1 = b.y - a.y;
        let dz1 = b.z - a.z;
        let dx2 = c.x - b.x;
        let dy2 = c.y - b.y;
        let dz2 = c.z - b.z;
        if dx1 * dy2 - dy1 * dx2 == 0 && dx1 * dz2 - dz1 * dx2 == 0 && dy1 * dz2 - dz1 * dy2 == 0 {
            continue;
        }
        out.push(b);
    }
    out.push(in_path[in_path.len - 1]);
    return out;
}

// Walks the horizontal segment between a and b (same Y) to verify every cell along the
// bounding corridor is walkable without hazards, so line-of-sight pruning never cuts into walls.
fn has_walkable_los(w: world::World&, a: Waypoint, b: Waypoint, prof: NavProfile) -> bool {
    if a.y != b.y { return false; }
    let dx = (b.x - a.x) as f64;
    let dz = (b.z - a.z) as f64;
    let dist = sqrt(dx * dx + dz * dz);
    if dist < 0.001 { return true; }
    let steps = (ceil(dist * 3.0) as i32) + 1;
    let y = a.y;
    for s in 1..steps {
        let t = (s as f64) / steps;
        let fx = a.x + 0.5 + dx * t;
        let fz = a.z + 0.5 + dz * t;
        let bx = floor(fx) as i32;
        let bz = floor(fz) as i32;
        let _, ok = cell_cost_and_walkable(w, bx, y, bz, prof, false);
        if !ok { return false; }
        // Check a small +/-0.28 mob half-width margin so corners are never clipped.
        let bx_lo = floor(fx - 0.28) as i32;
        let bx_hi = floor(fx + 0.28) as i32;
        let bz_lo = floor(fz - 0.28) as i32;
        let bz_hi = floor(fz + 0.28) as i32;
        if bx_lo != bx {
            let _, ok2 = cell_cost_and_walkable(w, bx_lo, y, bz, prof, false);
            if !ok2 { return false; }
        }
        if bx_hi != bx {
            let _, ok2 = cell_cost_and_walkable(w, bx_hi, y, bz, prof, false);
            if !ok2 { return false; }
        }
        if bz_lo != bz {
            let _, ok2 = cell_cost_and_walkable(w, bx, y, bz_lo, prof, false);
            if !ok2 { return false; }
        }
        if bz_hi != bz {
            let _, ok2 = cell_cost_and_walkable(w, bx, y, bz_hi, prof, false);
            if !ok2 { return false; }
        }
    }
    return true;
}

// Line-of-sight string-pulling path smoothing over a raw or collinear-pruned A* path.
fn smooth_path_los(w: world::World&, in_path: const Waypoint[:], prof: NavProfile) -> Waypoint[>..] {
    var out: Waypoint[>..] = [];
    if in_path.len <= 2 {
        for p in in_path { out.push(p); }
        return out;
    }
    var los:    Waypoint[>..] = [];
    var anchor: i64           = 0;
    los.push(in_path[0]);
    while anchor < in_path.len - 1 {
        var furthest = anchor + 1;
        var probe = in_path.len - 1;
        while probe > anchor + 1 {
            if has_walkable_los(w, in_path[anchor], in_path[probe], prof) {
                furthest = probe;
                break;
            }
            probe--;
        }
        los.push(in_path[furthest]);
        anchor = furthest;
    }
    out.append(smooth_path_collinear(los));
    return out;
}

// Full O(N log N) A* search with navigation profile, dictionary open/closed indexing,
// binary min-heap decrease-key, and line-of-sight + collinear path smoothing.
