// O(N log N) Binary Min-Heap A* Pathfinder with dictionary open/closed indexing,
// species navigation profiles (walk/avoid-water/can-open-doors/swim/climb/hop/fly),
// and collinear + line-of-sight path smoothing.
// Mirrors LivingWorld internal/mobs/path.go and internal/mobs/ai/navigation/navigation.go.
namespace pathfind;

import std;
import math;
import dictionary;
import gameplay.blocks;
import world.world;

const MAX_EXPAND:    i32 = 1024;
const MAX_STEP_UP:   i32 = 1;
const MAX_STEP_DOWN: i32 = 4;
const MALUS_BLOCKED: f32 = 1000000.0;

struct Waypoint {
    x: i32,
    y: i32,
    z: i32,
}

struct PosKey {
    x: i32,
    y: i32,
    z: i32,
}

fn hash(k: PosKey) -> u64 {
    let hx = ((k.x as! u32) as u64) * 73856093;
    let hy = ((k.y as! u32) as u64) * 19349663;
    let hz = ((k.z as! u32) as u64) * 83492791;
    var h = hx ^ hy ^ hz;
    h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (h >> 27)) * 0x94D049BB133111EB;
    return h ^ (h >> 31);
}

enum NavType {
    Walk,
    AvoidWater,
    CanOpenDoors,
    Swim,
    Climb,
    Hop,
    Fly,
}

struct NavProfile {
    nav_type:       NavType = NavType.Walk,
    avoid_water:    bool    = false,
    can_open_doors: bool    = false,
    can_swim:       bool    = false,
    can_climb:      bool    = false,
    can_fly:        bool    = false,
    water_malus:    f32     = 8.0,
    lava_malus:     f32     = MALUS_BLOCKED,
    cactus_malus:   f32     = MALUS_BLOCKED,
    max_step_up:    i32     = MAX_STEP_UP,
    max_step_down:  i32     = MAX_STEP_DOWN,
}

struct PathResult {
    found:      bool          = false,
    expansions: i32           = 0,
    budget_hit: bool          = false,
    nodes:      Waypoint[>..] = [],
}

struct AStarNode {
    x:        i32,
    y:        i32,
    z:        i32,
    g_cost:   f32,
    f_cost:   f32,
    parent:   i32,
    open:     bool = false,
    closed:   bool = false,
    heap_idx: i32  = -1,
}

fn default_land_profile() -> NavProfile {
    return NavProfile {
        nav_type:       NavType.Walk,
        avoid_water:    false,
        can_open_doors: false,
        can_swim:       false,
        can_climb:      false,
        can_fly:        false,
        water_malus:    8.0,
        lava_malus:     MALUS_BLOCKED,
        cactus_malus:   MALUS_BLOCKED,
        max_step_up:    MAX_STEP_UP,
        max_step_down:  MAX_STEP_DOWN,
    };
}

fn profile_for_nav(nt: NavType) -> NavProfile {
    return match nt {
        Walk => default_land_profile(),
        AvoidWater => NavProfile {
            nav_type:     NavType.AvoidWater,
            avoid_water:  true,
            water_malus:  MALUS_BLOCKED,
            lava_malus:   MALUS_BLOCKED,
            cactus_malus: MALUS_BLOCKED,
        },
        CanOpenDoors => NavProfile {
            nav_type:       NavType.CanOpenDoors,
            can_open_doors: true,
            water_malus:    8.0,
            lava_malus:     MALUS_BLOCKED,
            cactus_malus:   MALUS_BLOCKED,
        },
        Swim => NavProfile {
            nav_type:     NavType.Swim,
            can_swim:     true,
            water_malus:  0.0,
            lava_malus:   MALUS_BLOCKED,
            cactus_malus: MALUS_BLOCKED,
        },
        Climb => NavProfile {
            nav_type:     NavType.Climb,
            can_climb:    true,
            water_malus:  8.0,
            lava_malus:   MALUS_BLOCKED,
            cactus_malus: MALUS_BLOCKED,
            max_step_up:  2,
        },
        Hop => NavProfile {
            nav_type:     NavType.Hop,
            water_malus:  8.0,
            lava_malus:   MALUS_BLOCKED,
            cactus_malus: MALUS_BLOCKED,
        },
        Fly => NavProfile {
            nav_type:     NavType.Fly,
            can_fly:      true,
            avoid_water:  true,
            water_malus:  MALUS_BLOCKED,
            lava_malus:   8.0,
            cactus_malus: 0.0,
        },
    };
}

// Mirrors internal/mobs/ai/navigation/navigation.go NavProfileFor(mobType, movement).
fn nav_profile_for_species(mob_type: const u8[:]) -> NavProfile {
    if mob_type == "minecraft:zombie" || mob_type == "minecraft:husk" || mob_type == "minecraft:zombie_villager" {
        return profile_for_nav(NavType.CanOpenDoors);
    }
    if mob_type == "minecraft:drowned" {
        var p = profile_for_nav(NavType.Swim);
        p.can_open_doors = true;
        return p;
    }
    if mob_type == "minecraft:enderman" {
        return profile_for_nav(NavType.AvoidWater);
    }
    if mob_type == "minecraft:spider" || mob_type == "minecraft:cave_spider" {
        return profile_for_nav(NavType.Climb);
    }
    if mob_type == "minecraft:slime" {
        return profile_for_nav(NavType.Hop);
    }
    if mob_type == "minecraft:magma_cube" {
        var p = profile_for_nav(NavType.Hop);
        p.lava_malus = 8.0;
        p.water_malus = 8.0;
        return p;
    }
    if mob_type == "minecraft:wither_skeleton" {
        var p = default_land_profile();
        p.lava_malus = 8.0;
        p.water_malus = 8.0;
        return p;
    }
    if mob_type == "minecraft:blaze" || mob_type == "minecraft:phantom" || mob_type == "minecraft:ghast" {
        return profile_for_nav(NavType.Fly);
    }
    return default_land_profile();
}

// Identifies wooden door blocks by name suffix (future-proof for full 35k state registry).
fn is_door_block(id: u16) -> bool {
    if id == blocks::AIR { return false; }
    let nm = blocks::props(id).name;
    return ends_with(nm, "_door");
}

fn is_passable_for_profile(id: u16, prof: NavProfile) -> bool {
    if !blocks::is_solid(id) { return true; }
    if prof.can_open_doors && is_door_block(id) { return true; }
    return false;
}

fn block_malus(id: u16, prof: NavProfile) -> f32 {
    if id == blocks::LAVA { return prof.lava_malus; }
    if id == blocks::WATER { return prof.water_malus; }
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
        if !blocks::is_solid(below) && below != blocks::WATER && !(below == blocks::LAVA && prof.lava_malus < MALUS_BLOCKED) {
            // Allow swimming through open water columns for aquatic mobs.
            if !(prof.can_swim && feet == blocks::WATER) {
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

fn heap_sift_up(heap: i32[>..<]&, nodes: AStarNode[>..]&, start_pos: i64) {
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

fn heap_push(heap: i32[>..<]&, nodes: AStarNode[>..]&, node_idx: i32) {
    let pos = heap.len;
    heap.push(node_idx);
    nodes[node_idx].heap_idx = pos as i32;
    heap_sift_up(heap, nodes, pos);
}

fn heap_pop(heap: i32[>..<]&, nodes: AStarNode[>..]&) -> i32 {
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
    var res = PathResult {};
    if sx == gx && sy == gy && sz == gz {
        res.found = true;
        res.nodes.push(Waypoint { x: sx, y: sy, z: sz });
        return res;
    }

    let budget = if max_nodes > 0 { max_nodes } else { MAX_EXPAND };
    var nodes: AStarNode[>..] = [];
    var open:  i32[>..<]      = [];
    var index = dictionary<PosKey, i32> {};
    index.reserve(if budget < 256 { budget as i64 } else { 256 });

    let start_h = heuristic(sx, sy, sz, gx, gy, gz);
    nodes.push(AStarNode {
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
    heap_push(open, nodes, 0);

    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];

    var goal_idx: i32 = -1;
    var best_idx: i32 = 0;
    var best_h = start_h;

    while open.len > 0 && res.expansions < budget {
        let cur_idx = heap_pop(open, nodes);
        nodes[cur_idx].open = false;
        nodes[cur_idx].closed = true;
        let cur = nodes[cur_idx];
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

            // 2) Step up up to prof.max_step_up
            if !found_y {
                var up: i32 = 1;
                while up <= prof.max_step_up {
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
            }

            // 3) Step down up to prof.max_step_down
            if !found_y {
                var dn: i32 = 1;
                while dn <= prof.max_step_down {
                    let cy = cur.y - dn;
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

            if !found_y { continue; }

            let ng = cur.g_cost + step_cost;
            let key = PosKey { x: nx, y: ny, z: nz };
            let existing_ref = index.get(key);
            if existing_ref {
                let eidx = existing_ref;
                if nodes[eidx].closed || ng >= nodes[eidx].g_cost { continue; }
                nodes[eidx].g_cost = ng;
                nodes[eidx].f_cost = ng + heuristic(nx, ny, nz, gx, gy, gz);
                nodes[eidx].parent = cur_idx;
                if nodes[eidx].open && nodes[eidx].heap_idx >= 0 {
                    heap_sift_up(open, nodes, nodes[eidx].heap_idx);
                } else {
                    nodes[eidx].open = true;
                    heap_push(open, nodes, eidx);
                }
            } else {
                let nidx = nodes.len as i32;
                nodes.push(AStarNode {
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
                heap_push(open, nodes, nidx);
            }
        }

        // Flying and swimming mobs can also move vertically in place.
        if prof.can_fly || prof.can_swim {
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
                    if nodes[eidx].closed || ng >= nodes[eidx].g_cost { continue; }
                    nodes[eidx].g_cost = ng;
                    nodes[eidx].f_cost = ng + heuristic(cur.x, ny, cur.z, gx, gy, gz);
                    nodes[eidx].parent = cur_idx;
                    if nodes[eidx].open && nodes[eidx].heap_idx >= 0 {
                        heap_sift_up(open, nodes, nodes[eidx].heap_idx);
                    } else {
                        nodes[eidx].open = true;
                        heap_push(open, nodes, eidx);
                    }
                } else {
                    let nidx = nodes.len as i32;
                    nodes.push(AStarNode {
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
                    heap_push(open, nodes, nidx);
                }
            }
        }
    }

    if !res.found && res.expansions >= budget {
        res.budget_hit = true;
    }

    var rev: Waypoint[>..] = [];
    var trace = if goal_idx >= 0 { goal_idx } else { best_idx };
    while trace >= 0 {
        let n = nodes[trace];
        rev.push(Waypoint { x: n.x, y: n.y, z: n.z });
        trace = n.parent;
    }
    var raw: Waypoint[>..] = [];
    var i = rev.len;
    while i > 0 {
        i--;
        raw.push(rev[i]);
    }
    res.nodes = smooth_path_los(w, raw, prof);
    return res;
}

// Backwards-compatible A* entry point using default land profile + LOS smoothing.
fn find_path(w: world::World&, sx: i32, sy: i32, sz: i32, gx: i32, gy: i32, gz: i32, max_nodes: i32) -> Waypoint[>..] {
    let res = find_path_with_profile(w, sx, sy, sz, gx, gy, gz, max_nodes, default_land_profile());
    return copy(res.nodes);
}
