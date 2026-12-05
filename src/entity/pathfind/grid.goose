// Pathfinding walkability, terrain malus, binary min-heap, and LOS path smoothing.
namespace pathfind;

import std;
import math;
import gameplay.blocks;
import world.world;
import entity.pathfind.types;

var g_pf_name_buf:  u8[>..] = [];
var g_pf_state_buf: u8[>..] = [];

fn str_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || needle.len > hay.len { return false; }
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

// Fast-path for the most common non-special terrain blocks so A* avoids C string lookups on >95% of world cells.
fn is_plain_terrain_block(id: u16) -> bool {
    return id == blocks::AIR
        || id == blocks::STONE
        || id == blocks::GRASS_BLOCK
        || id == blocks::DIRT
        || id == blocks::COBBLESTONE
        || id == blocks::BEDROCK
        || id == blocks::DEEPSLATE
        || id == blocks::SAND
        || id == blocks::GRAVEL;
}

fn is_state_open(id: u16) -> bool {
    g_pf_state_buf.clear();
    blocks::append_canonical_state(id, g_pf_state_buf);
    return str_has_sub(g_pf_state_buf, "open=true");
}

fn is_state_lit(id: u16) -> bool {
    g_pf_state_buf.clear();
    blocks::append_canonical_state(id, g_pf_state_buf);
    return str_has_sub(g_pf_state_buf, "lit=true");
}

fn is_any_door_block(id: u16) -> bool {
    if is_plain_terrain_block(id) { return false; }
    g_pf_name_buf.clear();
    blocks::append_name(id, g_pf_name_buf);
    return ends_with(g_pf_name_buf, "_door") && !ends_with(g_pf_name_buf, "_trapdoor");
}

fn is_iron_door_block(id: u16) -> bool {
    if is_plain_terrain_block(id) { return false; }
    g_pf_name_buf.clear();
    blocks::append_name(id, g_pf_name_buf);
    return g_pf_name_buf == "minecraft:iron_door" || g_pf_name_buf == "iron_door";
}

fn is_door_block(id: u16) -> bool {
    return is_any_door_block(id) && !is_iron_door_block(id);
}

fn is_fence_gate_block(id: u16) -> bool {
    if is_plain_terrain_block(id) { return false; }
    g_pf_name_buf.clear();
    blocks::append_name(id, g_pf_name_buf);
    return ends_with(g_pf_name_buf, "_fence_gate");
}

fn is_fence_or_wall_block(id: u16) -> bool {
    if is_plain_terrain_block(id) { return false; }
    g_pf_name_buf.clear();
    blocks::append_name(id, g_pf_name_buf);
    if ends_with(g_pf_name_buf, "_fence") || ends_with(g_pf_name_buf, "_wall") { return true; }
    if ends_with(g_pf_name_buf, "_fence_gate") { return !is_state_open(id); }
    return false;
}

fn is_fire_hazard_block(id: u16) -> bool {
    if is_plain_terrain_block(id) { return false; }
    if id == blocks::MAGMA_BLOCK { return true; }
    g_pf_name_buf.clear();
    blocks::append_name(id, g_pf_name_buf);
    if g_pf_name_buf == "minecraft:fire" || g_pf_name_buf == "minecraft:soul_fire" {
        return true;
    }
    if g_pf_name_buf == "minecraft:campfire" || g_pf_name_buf == "minecraft:soul_campfire" {
        return is_state_lit(id);
    }
    return false;
}

fn is_damage_other_block(id: u16) -> bool {
    if is_plain_terrain_block(id) { return false; }
    if id >= blocks::CACTUS && id < blocks::CACTUS + 16 { return true; }
    g_pf_name_buf.clear();
    blocks::append_name(id, g_pf_name_buf);
    return g_pf_name_buf == "minecraft:cactus"
        || g_pf_name_buf == "minecraft:sweet_berry_bush"
        || g_pf_name_buf == "minecraft:wither_rose";
}

fn classify_block(id: u16) -> PathNodeType {
    if id == blocks::AIR { return PathNodeType.Open; }
    if blocks::is_lava(id) { return PathNodeType.Lava; }
    if blocks::is_water(id) || blocks::is_waterlogged(id) { return PathNodeType.Water; }
    if is_fire_hazard_block(id) { return PathNodeType.DamageFire; }
    if is_damage_other_block(id) { return PathNodeType.DamageOther; }
    if blocks::is_climbable(id) { return PathNodeType.Climbable; }
    if is_any_door_block(id) {
        if is_state_open(id) { return PathNodeType.DoorOpen; }
        if is_iron_door_block(id) { return PathNodeType.DoorIronClosed; }
        return PathNodeType.DoorWoodClosed;
    }
    if is_fence_gate_block(id) {
        return if is_state_open(id) { PathNodeType.DoorOpen } else { PathNodeType.Fence };
    }
    if is_fence_or_wall_block(id) { return PathNodeType.Fence; }
    if blocks::is_solid(id) { return PathNodeType.Blocked; }
    return PathNodeType.Open;
}

fn is_passable_for_profile(id: u16, prof: NavProfile) -> bool {
    if is_any_door_block(id) {
        if is_state_open(id) { return true; }
        return prof.can_open_doors && !is_iron_door_block(id);
    }
    if is_fence_gate_block(id) {
        return is_state_open(id);
    }
    if !blocks::is_solid(id) { return true; }
    return false;
}

fn block_malus(id: u16, prof: NavProfile) -> f32 {
    if blocks::is_lava(id) { return prof.lava_malus; }
    if blocks::is_water(id) || blocks::is_waterlogged(id) { return prof.water_malus; }
    if is_fire_hazard_block(id) { return prof.fire_malus; }
    if is_damage_other_block(id) { return prof.cactus_malus; }
    if is_any_door_block(id) && !is_state_open(id) {
        if is_iron_door_block(id) { return MALUS_BLOCKED; }
        return if prof.can_open_doors { prof.door_closed_malus } else { MALUS_BLOCKED };
    }
    if blocks::is_climbable(id) { return prof.climb_malus; }
    return 0.0;
}

fn has_adjacent_solid_wall_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return blocks::is_solid(world::get_block_dim(w, dim, x + 1, y, z))
        || blocks::is_solid(world::get_block_dim(w, dim, x - 1, y, z))
        || blocks::is_solid(world::get_block_dim(w, dim, x, y, z + 1))
        || blocks::is_solid(world::get_block_dim(w, dim, x, y, z - 1));
}

fn has_adjacent_solid_wall(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return has_adjacent_solid_wall_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn adjacent_danger_malus_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, prof: NavProfile) -> f32 {
    if prof.danger_fire_malus <= 0.0 && prof.danger_other_malus <= 0.0 {
        return 0.0;
    }
    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];
    var best: f32 = 0.0;
    for d in 4 {
        let nb = world::get_block_dim(w, dim, x + dx4[d], y, z + dz4[d]);
        if nb == blocks::AIR || is_plain_terrain_block(nb) { continue; }
        if blocks::is_lava(nb) || is_fire_hazard_block(nb) {
            if prof.danger_fire_malus > best { best = prof.danger_fire_malus; }
        } else if is_damage_other_block(nb) {
            if prof.danger_other_malus > best { best = prof.danger_other_malus; }
        }
    }
    return best;
}

fn adjacent_danger_malus(w: world::World&, x: i32, y: i32, z: i32, prof: NavProfile) -> f32 {
    return adjacent_danger_malus_dim(w, world::DIM_OVERWORLD, x, y, z, prof);
}

fn cell_cost_and_walkable_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, prof: NavProfile, is_goal: bool) -> f32, bool {
    let feet = world::get_block_dim(w, dim, x, y, z);
    let head = world::get_block_dim(w, dim, x, y + 1, z);
    let below = world::get_block_dim(w, dim, x, y - 1, z);

    if !is_passable_for_profile(feet, prof) || !is_passable_for_profile(head, prof) {
        return 0.0, false;
    }
    if !prof.can_fly {
        // Fences, walls, and closed fence gates are 1.5 blocks tall and cannot be stepped onto.
        if is_fence_or_wall_block(below) {
            return 0.0, false;
        }
        let climb_supported = blocks::is_climbable(feet)
            || blocks::is_climbable(below)
            || (prof.can_climb && has_adjacent_solid_wall_dim(w, dim, x, y, z));
        if !blocks::is_solid(below)
            && !blocks::is_water(below)
            && !blocks::is_waterlogged(below)
            && !(blocks::is_lava(below) && prof.lava_malus < MALUS_BLOCKED)
            && !(prof.can_swim && blocks::is_water(feet))
            && !climb_supported {
            return 0.0, false;
        }
    }

    let mf = block_malus(feet, prof);
    let mh = block_malus(head, prof);
    let mb = block_malus(below, prof);
    var m = if mf > mb { mf } else { mb };
    if mh > m { m = mh; }
    if m >= MALUS_BLOCKED { return 0.0, false; }

    var malus: f32 = 0.0;
    if !is_goal {
        let adj = adjacent_danger_malus_dim(w, dim, x, y, z, prof);
        if adj > m { m = adj; }
        malus = m;
    }
    return 1.0 + malus, true;
}

fn cell_cost_and_walkable(w: world::World&, x: i32, y: i32, z: i32, prof: NavProfile, is_goal: bool) -> f32, bool {
    return cell_cost_and_walkable_dim(w, world::DIM_OVERWORLD, x, y, z, prof, is_goal);
}

fn terrain_malus_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> f32, bool {
    return cell_cost_and_walkable_dim(w, dim, x, y, z, default_land_profile(), false);
}

// Backwards-compatible terrain check using default land profile.
fn terrain_malus(w: world::World&, x: i32, y: i32, z: i32) -> f32, bool {
    return terrain_malus_dim(w, world::DIM_OVERWORLD, x, y, z);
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
    while i > 0 && i < heap.len {
        let p = (i - 1) / 2;
        let hi = heap[i] as i64;
        let hp = heap[p] as i64;
        if hi < 0 || hi >= nodes.len || hp < 0 || hp >= nodes.len { break; }
        if node_less(nodes[hi], nodes[hp]) {
            heap[i] = hp as i32;
            heap[p] = hi as i32;
            nodes[hp].heap_idx = i as i32;
            nodes[hi].heap_idx = p as i32;
            i = p;
        } else {
            break;
        }
    }
}

fn heap_push(heap: i32[>..<]&, nodes: AStarNode[>..<]&, node_idx: i32) {
    let pos = heap.len;
    heap.push(node_idx);
    let ni = node_idx as i64;
    if ni >= 0 && ni < nodes.len {
        nodes[ni].heap_idx = pos as i32;
    }
    heap_sift_up(heap, nodes, pos);
}

fn heap_pop(heap: i32[>..<]&, nodes: AStarNode[>..<]&) -> i32 {
    if heap.len == 0 { return -1; }
    let top = heap[0];
    let last = heap.pop();
    let top_i = top as i64;
    if top_i >= 0 && top_i < nodes.len {
        nodes[top_i].heap_idx = -1;
    }
    if heap.len > 0 {
        heap[0] = last;
        let last_i = last as i64;
        if last_i >= 0 && last_i < nodes.len {
            nodes[last_i].heap_idx = 0;
        }
        var i: i64 = 0;
        while i < heap.len {
            let l = i * 2 + 1;
            let r = i * 2 + 2;
            var smallest = i;
            if l < heap.len {
                let hl = heap[l] as i64;
                let hs = heap[smallest] as i64;
                if hl >= 0 && hl < nodes.len && hs >= 0 && hs < nodes.len && node_less(nodes[hl], nodes[hs]) {
                    smallest = l;
                }
            }
            if r < heap.len && smallest < heap.len {
                let hr = heap[r] as i64;
                let hs = heap[smallest] as i64;
                if hr >= 0 && hr < nodes.len && hs >= 0 && hs < nodes.len && node_less(nodes[hr], nodes[hs]) {
                    smallest = r;
                }
            }
            if smallest == i || smallest >= heap.len { break; }
            let hi = heap[i] as i64;
            let hs = heap[smallest] as i64;
            heap[i] = hs as i32;
            heap[smallest] = hi as i32;
            if hs >= 0 && hs < nodes.len { nodes[hs].heap_idx = i as i32; }
            if hi >= 0 && hi < nodes.len { nodes[hi].heap_idx = smallest as i32; }
            i = smallest;
        }
    }
    return top;
}

// Allocation-free collinear waypoint pruning into caller-provided scratch buffer.
fn smooth_path_collinear_into(in_path: const Waypoint[:], out: Waypoint[>..<]&) {
    out.clear();
    if in_path.len <= 2 {
        for p in in_path { out.push(p); }
        return;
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
fn has_walkable_los_dim(w: world::World&, dim: i32, a: Waypoint, b: Waypoint, prof: NavProfile) -> bool {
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
        let c0, ok = cell_cost_and_walkable_dim(w, dim, bx, y, bz, prof, false);
        if !ok || c0 > 1.01 { return false; }
        // Check a small +/-0.28 mob half-width margin so corners are never clipped.
        let bx_lo = floor(fx - 0.28) as i32;
        let bx_hi = floor(fx + 0.28) as i32;
        let bz_lo = floor(fz - 0.28) as i32;
        let bz_hi = floor(fz + 0.28) as i32;
        if bx_lo != bx {
            let c2, ok2 = cell_cost_and_walkable_dim(w, dim, bx_lo, y, bz, prof, false);
            if !ok2 || c2 > 1.01 { return false; }
        }
        if bx_hi != bx {
            let c2, ok2 = cell_cost_and_walkable_dim(w, dim, bx_hi, y, bz, prof, false);
            if !ok2 || c2 > 1.01 { return false; }
        }
        if bz_lo != bz {
            let c2, ok2 = cell_cost_and_walkable_dim(w, dim, bx, y, bz_lo, prof, false);
            if !ok2 || c2 > 1.01 { return false; }
        }
        if bz_hi != bz {
            let c2, ok2 = cell_cost_and_walkable_dim(w, dim, bx, y, bz_hi, prof, false);
            if !ok2 || c2 > 1.01 { return false; }
        }
    }
    return true;
}

fn has_walkable_los(w: world::World&, a: Waypoint, b: Waypoint, prof: NavProfile) -> bool {
    return has_walkable_los_dim(w, world::DIM_OVERWORLD, a, b, prof);
}

// Allocation-free line-of-sight string-pulling path smoothing into caller-provided scratch buffers.
fn smooth_path_los_into_dim(
    w:       world::World&,
    dim:     i32,
    in_path: const Waypoint[:],
    prof:    NavProfile,
    los_buf: Waypoint[>..<]&,
    out:     Waypoint[>..<]&,
) {
    out.clear();
    if in_path.len <= 2 {
        for p in in_path { out.push(p); }
        return;
    }
    los_buf.clear();
    var anchor: i64 = 0;
    los_buf.push(in_path[0]);
    while anchor >= 0 && anchor < in_path.len - 1 {
        var furthest = anchor + 1;
        var probe = in_path.len - 1;
        while probe > anchor + 1 && probe < in_path.len {
            if has_walkable_los_dim(w, dim, in_path[anchor], in_path[probe], prof) {
                furthest = probe;
                break;
            }
            probe--;
        }
        if furthest >= 0 && furthest < in_path.len {
            los_buf.push(in_path[furthest]);
        }
        anchor = furthest;
    }
    smooth_path_collinear_into(los_buf, out);
}

fn smooth_path_los_into(
    w:       world::World&,
    in_path: const Waypoint[:],
    prof:    NavProfile,
    los_buf: Waypoint[>..<]&,
    out:     Waypoint[>..<]&,
) {
    smooth_path_los_into_dim(w, world::DIM_OVERWORLD, in_path, prof, los_buf, out);
}

// Line-of-sight string-pulling path smoothing over a raw or collinear-pruned A* path.
fn smooth_path_los_dim(w: world::World&, dim: i32, in_path: const Waypoint[:], prof: NavProfile) -> Waypoint[>..] {
    var out: Waypoint[>..] = [];
    if in_path.len <= 2 {
        for p in in_path { out.push(p); }
        return out;
    }
    var los:    Waypoint[>..] = [];
    var anchor: i64           = 0;
    los.push(in_path[0]);
    while anchor >= 0 && anchor < in_path.len - 1 {
        var furthest = anchor + 1;
        var probe = in_path.len - 1;
        while probe > anchor + 1 && probe < in_path.len {
            if has_walkable_los_dim(w, dim, in_path[anchor], in_path[probe], prof) {
                furthest = probe;
                break;
            }
            probe--;
        }
        if furthest >= 0 && furthest < in_path.len {
            los.push(in_path[furthest]);
        }
        anchor = furthest;
    }
    out.append(smooth_path_collinear(los));
    return out;
}

fn smooth_path_los(w: world::World&, in_path: const Waypoint[:], prof: NavProfile) -> Waypoint[>..] {
    return smooth_path_los_dim(w, world::DIM_OVERWORLD, in_path, prof);
}

// Full O(N log N) A* search with navigation profile, dictionary open/closed indexing,
// binary min-heap decrease-key, and line-of-sight + collinear path smoothing.
