// Pathfinding walkability, terrain malus, binary min-heap, and LOS path smoothing.
namespace pathfind;

import std;
import math;
import gameplay.blocks;
import world.chunk;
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

// Fast-path for common non-special terrain blocks so A* avoids C string lookups on >98% of world cells.
// Strictly excludes doors, fences, walls, fence gates, lava, fire/campfire/magma, and cactus/berry/wither_rose.
fn is_plain_terrain_block(id: u16) -> bool {
    return id == blocks::AIR
        || id == blocks::STONE
        || id == blocks::GRASS_BLOCK
        || id == blocks::DIRT
        || id == blocks::COBBLESTONE
        || id == blocks::BEDROCK
        || id == blocks::DEEPSLATE
        || id == blocks::SAND
        || id == blocks::RED_SAND
        || id == blocks::GRAVEL
        || id == blocks::GRANITE
        || id == blocks::DIORITE
        || id == blocks::ANDESITE
        || id == blocks::OAK_PLANKS
        || id == blocks::OAK_LOG
        || id == blocks::GLASS
        || id == blocks::OBSIDIAN
        || id == blocks::SHORT_GRASS
        || id == blocks::SEAGRASS
        || id == blocks::SNOW
        || id == blocks::ICE
        || id == blocks::SNOW_BLOCK
        || id == blocks::NETHERRACK
        || id == blocks::SOUL_SAND
        || id == blocks::GLOWSTONE
        || id == blocks::MYCELIUM
        || id == blocks::END_STONE
        || id == blocks::CAVE_AIR
        || id == blocks::VOID_AIR
        || id == blocks::TORCH
        || id == blocks::REDSTONE_TORCH
        || id == blocks::REDSTONE_WIRE
        || id == blocks::WHEAT
        || id == blocks::SUGAR_CANE
        || id == blocks::COAL_ORE
        || id == blocks::IRON_ORE
        || id == blocks::GOLD_ORE
        || id == blocks::DIAMOND_ORE
        || (blocks::is_water(id) && !blocks::is_waterlogged(id))
        || blocks::is_leaves(id);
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

fn pfgr_is_lava_block(id: u16) -> bool {
    if blocks::is_lava(id) { return true; }
    if is_plain_terrain_block(id) { return false; }
    g_pf_name_buf.clear();
    blocks::append_name(id, g_pf_name_buf);
    return g_pf_name_buf == "minecraft:lava_cauldron";
}

fn is_damage_other_block(id: u16) -> bool {
    if is_plain_terrain_block(id) { return false; }
    if id >= blocks::CACTUS && id < blocks::CACTUS + 16 { return true; }
    g_pf_name_buf.clear();
    blocks::append_name(id, g_pf_name_buf);
    return g_pf_name_buf == "minecraft:cactus"
        || g_pf_name_buf == "minecraft:sweet_berry_bush"
        || g_pf_name_buf == "minecraft:wither_rose"
        || g_pf_name_buf == "minecraft:pointed_dripstone";
}

fn classify_block(id: u16) -> PathNodeType {
    if blocks::is_air_like(id) { return PathNodeType.Open; }
    if pfgr_is_lava_block(id) { return PathNodeType.Lava; }
    if is_fire_hazard_block(id) { return PathNodeType.DamageFire; }
    if is_damage_other_block(id) { return PathNodeType.DamageOther; }
    if is_any_door_block(id) {
        if is_state_open(id) { return PathNodeType.DoorOpen; }
        if is_iron_door_block(id) { return PathNodeType.DoorIronClosed; }
        return PathNodeType.DoorWoodClosed;
    }
    if is_fence_gate_block(id) {
        return if is_state_open(id) { PathNodeType.DoorOpen } else { PathNodeType.Fence };
    }
    if is_fence_or_wall_block(id) { return PathNodeType.Fence; }
    if blocks::is_climbable(id) { return PathNodeType.Climbable; }
    if blocks::is_water(id) && !blocks::is_waterlogged(id) { return PathNodeType.Water; }
    if blocks::is_solid(id) { return PathNodeType.Blocked; }
    if blocks::is_waterlogged(id) { return PathNodeType.Water; }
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
    if pfgr_is_lava_block(id) { return prof.lava_malus; }
    if is_fire_hazard_block(id) { return prof.fire_malus; }
    if is_damage_other_block(id) { return prof.cactus_malus; }
    if is_any_door_block(id) && !is_state_open(id) {
        if is_iron_door_block(id) { return MALUS_BLOCKED; }
        return if prof.can_open_doors { prof.door_closed_malus } else { MALUS_BLOCKED };
    }
    if blocks::is_water(id) || blocks::is_waterlogged(id) {
        if blocks::is_climbable(id) && prof.climb_malus > prof.water_malus {
            return prof.climb_malus;
        }
        return prof.water_malus;
    }
    if blocks::is_climbable(id) { return prof.climb_malus; }
    return 0.0;
}

fn has_adjacent_solid_wall_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if y < chunk::dim_min_y(dim) || y > chunk::dim_max_y(dim) { return false; }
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
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    if y < min_y || y > max_y + 1 { return 0.0; }
    let max_possible = if prof.danger_fire_malus > prof.danger_other_malus {
        prof.danger_fire_malus
    } else {
        prof.danger_other_malus
    };
    var best: f32 = 0.0;
    let cx = world::floor_div16(x);
    let cz = world::floor_div16(z);
    let lx = x - cx * 16;
    let lz = z - cz * 16;

    // Fast path (~76.5% of cells): all 16 neighbors live in the same loaded chunk -> 1 chunk lookup instead of 16.
    if lx >= 1 && lx <= 14 && lz >= 1 && lz <= 14 {
        let cidx = world::find_chunk_dim(w, dim, cx, cz);
        if cidx < 0 || cidx >= w.chunks.len { return 0.0; }
        let c .= w.chunks[cidx];
        var dx: i32 = -1;
        while dx <= 1 {
            var dz: i32 = -1;
            while dz <= 1 {
                if dx != 0 || dz != 0 {
                    let nlx = lx + dx;
                    let nlz = lz + dz;
                    var dy: i32 = 0;
                    while dy < 2 {
                        let ny = y - dy;
                        if ny >= min_y && ny <= max_y {
                            let nb = chunk::get_block(c, nlx, ny, nlz);
                            if !is_plain_terrain_block(nb) {
                                if pfgr_is_lava_block(nb) || is_fire_hazard_block(nb) {
                                    if prof.danger_fire_malus > best {
                                        best = prof.danger_fire_malus;
                                        if best >= max_possible { return best; }
                                    }
                                } else if is_damage_other_block(nb) {
                                    if prof.danger_other_malus > best {
                                        best = prof.danger_other_malus;
                                        if best >= max_possible { return best; }
                                    }
                                }
                            }
                        }
                        dy++;
                    }
                }
                dz++;
            }
            dx++;
        }
        return best;
    }

    // Chunk-boundary / Y-edge path: loaded-only reads with last-chunk caching (never triggers chunk generation).
    var cache_cx:   i32 = cx;
    var cache_cz:   i32 = cz;
    var cache_cidx: i64 = world::find_chunk_dim(w, dim, cx, cz);
    var dx:         i32 = -1;
    while dx <= 1 {
        let nx = x + dx;
        let ncx = world::floor_div16(nx);
        let nlx = nx - ncx * 16;
        var dz: i32 = -1;
        while dz <= 1 {
            if dx != 0 || dz != 0 {
                let nz = z + dz;
                let ncz = world::floor_div16(nz);
                let nlz = nz - ncz * 16;
                if ncx != cache_cx || ncz != cache_cz {
                    cache_cx = ncx;
                    cache_cz = ncz;
                    cache_cidx = world::find_chunk_dim(w, dim, ncx, ncz);
                }
                if cache_cidx >= 0 && cache_cidx < w.chunks.len {
                    let c .= w.chunks[cache_cidx];
                    var dy: i32 = 0;
                    while dy < 2 {
                        let ny = y - dy;
                        if ny >= min_y && ny <= max_y {
                            let nb = chunk::get_block(c, nlx, ny, nlz);
                            if !is_plain_terrain_block(nb) {
                                if pfgr_is_lava_block(nb) || is_fire_hazard_block(nb) {
                                    if prof.danger_fire_malus > best {
                                        best = prof.danger_fire_malus;
                                        if best >= max_possible { return best; }
                                    }
                                } else if is_damage_other_block(nb) {
                                    if prof.danger_other_malus > best {
                                        best = prof.danger_other_malus;
                                        if best >= max_possible { return best; }
                                    }
                                }
                            }
                        }
                        dy++;
                    }
                }
            }
            dz++;
        }
        dx++;
    }
    return best;
}

fn adjacent_danger_malus(w: world::World&, x: i32, y: i32, z: i32, prof: NavProfile) -> f32 {
    return adjacent_danger_malus_dim(w, world::DIM_OVERWORLD, x, y, z, prof);
}

fn cell_cost_and_walkable_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, prof: NavProfile, is_goal: bool) -> f32, bool {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    var feet:  u16 = blocks::AIR;
    var head:  u16 = blocks::AIR;
    var below: u16 = blocks::AIR;
    let cx = world::floor_div16(x);
    let cz = world::floor_div16(z);
    let cidx = world::find_chunk_dim(w, dim, cx, cz);
    if cidx >= 0 && cidx < w.chunks.len && y >= min_y && y <= max_y + 1 {
        let c .= w.chunks[cidx];
        let lx = x - cx * 16;
        let lz = z - cz * 16;
        feet = chunk::get_block(c, lx, y, lz);
        head = chunk::get_block(c, lx, y + 1, lz);
        below = chunk::get_block(c, lx, y - 1, lz);
    } else {
        feet = if y >= min_y && y <= max_y { world::get_block_dim(w, dim, x, y, z) } else { blocks::AIR };
        head = if y >= min_y - 1 && y < max_y { world::get_block_dim(w, dim, x, y + 1, z) } else { blocks::AIR };
        below = if y > min_y && y <= max_y + 1 { world::get_block_dim(w, dim, x, y - 1, z) } else { blocks::AIR };
    }

    if (feet != blocks::AIR && !is_passable_for_profile(feet, prof))
        || (head != blocks::AIR && !is_passable_for_profile(head, prof)) {
        return 0.0, false;
    }
    if !prof.can_fly {
        // Fences, walls, and closed fence gates are 1.5 blocks tall and cannot be stepped onto.
        if is_fence_or_wall_block(below) {
            return 0.0, false;
        }
        let climb_supported = (feet != blocks::AIR && blocks::is_climbable(feet))
            || blocks::is_climbable(below)
            || (prof.can_climb && has_adjacent_solid_wall_dim(w, dim, x, y, z));
        if !blocks::is_solid(below)
            && !blocks::is_water(below)
            && !blocks::is_waterlogged(below)
            && !(pfgr_is_lava_block(below) && prof.lava_malus < MALUS_BLOCKED)
            && !(prof.can_swim && (blocks::is_water(feet) || blocks::is_waterlogged(feet)))
            && !climb_supported {
            return 0.0, false;
        }
    }

    let mf: f32 = if feet == blocks::AIR { 0.0 } else { block_malus(feet, prof) };
    let mh: f32 = if head == blocks::AIR { 0.0 } else { block_malus(head, prof) };
    let mb = block_malus(below, prof);
    var m = if mf > mb { mf } else { mb };
    if mh > m { m = mh; }
    if m >= MALUS_BLOCKED { return 0.0, false; }

    var malus: f32 = 0.0;
    if !is_goal {
        let adj = adjacent_danger_malus_dim(w, dim, x, y, z, prof);
        if adj >= MALUS_BLOCKED { return 0.0, false; }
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
        let dx1 = (b.x as i64) - a.x;
        let dy1 = (b.y as i64) - a.y;
        let dz1 = (b.z as i64) - a.z;
        let dx2 = (c.x as i64) - b.x;
        let dy2 = (c.y as i64) - b.y;
        let dz2 = (c.z as i64) - b.z;
        if dx1 * dy2 - dy1 * dx2 == 0
            && dx1 * dz2 - dz1 * dx2 == 0
            && dy1 * dz2 - dz1 * dy2 == 0
            && dx1 * dx2 + dy1 * dy2 + dz1 * dz2 >= 0 {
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
        let dx1 = (b.x as i64) - a.x;
        let dy1 = (b.y as i64) - a.y;
        let dz1 = (b.z as i64) - a.z;
        let dx2 = (c.x as i64) - b.x;
        let dy2 = (c.y as i64) - b.y;
        let dz2 = (c.z as i64) - b.z;
        if dx1 * dy2 - dy1 * dx2 == 0
            && dx1 * dz2 - dz1 * dx2 == 0
            && dy1 * dz2 - dz1 * dy2 == 0
            && dx1 * dx2 + dy1 * dy2 + dz1 * dz2 >= 0 {
            continue;
        }
        out.push(b);
    }
    out.push(in_path[in_path.len - 1]);
    return out;
}

const LOS_MAX_LOOKAHEAD: i64 = 16;
const LOS_MAX_STEPS:     i32 = 1024;

// Walks the horizontal segment between a and b (same Y) to verify every cell along the
// bounding corridor is walkable without hazards, so line-of-sight pruning never cuts into walls.
// Deduplicates consecutive (bx, bz) and margin cells to avoid 3x redundant evaluations per block.
fn has_walkable_los_dim(w: world::World&, dim: i32, a: Waypoint, b: Waypoint, prof: NavProfile) -> bool {
    if a.y != b.y { return false; }
    let dx_i = (b.x as i64) - a.x;
    let dz_i = (b.z as i64) - a.z;
    let dx = dx_i as f64;
    let dz = dz_i as f64;
    let dist = sqrt(dx * dx + dz * dz);
    if dist < 0.001 { return true; }
    let raw_steps = ceil(dist * 3.0) + 1.0;
    if !is_finite(raw_steps) || raw_steps > LOS_MAX_STEPS { return false; }
    let steps = raw_steps as i32;
    let y = a.y;
    var has_last = false;
    var last_bx:   i32 = 0;
    var last_bz:   i32 = 0;
    var last_lo_x: i32 = 0;
    var last_hi_x: i32 = 0;
    var last_lo_z: i32 = 0;
    var last_hi_z: i32 = 0;
    var s:         i32 = 1;
    while s < steps {
        let sf: f64 = s;
        let t = sf / steps;
        let fx = a.x + 0.5 + dx * t;
        let fz = a.z + 0.5 + dz * t;
        let bx = floor(fx) as i32;
        let bz = floor(fz) as i32;
        if !has_last || bx != last_bx || bz != last_bz {
            let c0, ok = cell_cost_and_walkable_dim(w, dim, bx, y, bz, prof, false);
            if !ok || c0 > 1.01 { return false; }
        }
        // Check a small +/-0.28 mob half-width margin so corners are never clipped.
        let bx_lo = floor(fx - 0.28) as i32;
        let bx_hi = floor(fx + 0.28) as i32;
        let bz_lo = floor(fz - 0.28) as i32;
        let bz_hi = floor(fz + 0.28) as i32;
        if bx_lo != bx && (!has_last || bx_lo != last_lo_x || bz != last_bz) {
            let c2, ok2 = cell_cost_and_walkable_dim(w, dim, bx_lo, y, bz, prof, false);
            if !ok2 || c2 > 1.01 { return false; }
        }
        if bx_hi != bx && (!has_last || bx_hi != last_hi_x || bz != last_bz) {
            let c2, ok2 = cell_cost_and_walkable_dim(w, dim, bx_hi, y, bz, prof, false);
            if !ok2 || c2 > 1.01 { return false; }
        }
        if bz_lo != bz && (!has_last || bx != last_bx || bz_lo != last_lo_z) {
            let c2, ok2 = cell_cost_and_walkable_dim(w, dim, bx, y, bz_lo, prof, false);
            if !ok2 || c2 > 1.01 { return false; }
        }
        if bz_hi != bz && (!has_last || bx != last_bx || bz_hi != last_hi_z) {
            let c2, ok2 = cell_cost_and_walkable_dim(w, dim, bx, y, bz_hi, prof, false);
            if !ok2 || c2 > 1.01 { return false; }
        }
        has_last = true;
        last_bx = bx;
        last_bz = bz;
        last_lo_x = bx_lo;
        last_hi_x = bx_hi;
        last_lo_z = bz_lo;
        last_hi_z = bz_hi;
        s++;
    }
    return true;
}

fn has_walkable_los(w: world::World&, a: Waypoint, b: Waypoint, prof: NavProfile) -> bool {
    return has_walkable_los_dim(w, world::DIM_OVERWORLD, a, b, prof);
}

// Allocation-free line-of-sight string-pulling path smoothing into caller-provided scratch buffers.
// Bounded lookahead (LOS_MAX_LOOKAHEAD) prevents O(L^3) worst-case probes on long obstructed paths
// while subsequent collinear pruning still collapses arbitrary-length straight segments.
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
        let anchor_y = in_path[anchor].y;
        let cap_probe = anchor + LOS_MAX_LOOKAHEAD;
        var probe = if cap_probe < in_path.len - 1 { cap_probe } else { in_path.len - 1 };
        while probe > anchor + 1 && probe < in_path.len {
            if in_path[probe].y == anchor_y && has_walkable_los_dim(w, dim, in_path[anchor], in_path[probe], prof) {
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
        let anchor_y = in_path[anchor].y;
        let cap_probe = anchor + LOS_MAX_LOOKAHEAD;
        var probe = if cap_probe < in_path.len - 1 { cap_probe } else { in_path.len - 1 };
        while probe > anchor + 1 && probe < in_path.len {
            if in_path[probe].y == anchor_y && has_walkable_los_dim(w, dim, in_path[anchor], in_path[probe], prof) {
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
