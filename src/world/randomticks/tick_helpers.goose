// Random tick per-block execution and Overworld loaded-chunk driver.
//
// Public invariants:
// - Per-tick work is bounded by `RANDOM_TICK_WORK_BUDGET_NS` (4 ms) and `MAX_PENDING_LEAVES = 2048` across
//   `DEFAULT_SIM_DISTANCE = 8` Chebyshev chunk radius.
// - `seed_section_lcg` and `clear_pending_leaves` reset global random-tick state deterministically; leaves decay
//   only when non-persistent and `distance == 7`.
namespace randomticks;

import std;
import os;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import world.chunk;
import world.world;
import world.randomticks.helpers;
import world.randomticks.growth;

const MAX_PENDING_LEAVES:         i64 = 2048;
const MAX_LEAF_RELAX_OPS:         i64 = 4096;
const RANDOM_TICK_WORK_BUDGET_NS: i64 = 4000000; // 4ms hard cap per tick
const DEFAULT_SIM_DISTANCE:       i32 = 8;       // 8-chunk Chebyshev radius around online players

struct PlayerChunk {
    cx:  i32 = 0,
    cz:  i32 = 0,
    dim: i32 = 0,
}

var g_pending_leaves: PendingLeaf[>..]     = [];
var g_rt_log_break_q: LeafNode[>..]        = [];
var g_rt_leaf_loot:   item::ItemStack[>..] = [];
var g_rt_cursor:      i64                  = 0;
var g_lcg_rand_value: u32                  = 0x12345678;

fn seed_section_lcg(seed: u32) {
    g_lcg_rand_value = seed;
}

fn clear_pending_leaves() {
    g_pending_leaves.clear();
}

// Attempt to decay a single non-persistent leaf block with distance == 7 in any dimension.
// Uses gameplay::loot for exact vanilla sapling (5% / jungle 2.5%), stick (2% x1-2), and apple (0.5% oak/dark_oak) drops.
fn try_decay_leaf_dim(
    w:         world::World&,
    dim:       i32,
    r:         rng&,
    x:         i32,
    y:         i32,
    z:         i32,
    out_drops: LeafDrop[>..]&,
) -> bool {
    let id, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || !blocks::is_leaves(id) { return false; }
    if is_persistent_leaf(id) { return false; }
    if leaf_distance(id) != 7 { return false; }
    if has_nearby_log_dim(w, dim, x, y, z) {
        let _ = update_leaf_distance_dim(w, dim, x, y, z);
        return false;
    }

    g_rt_leaf_loot.clear();
    loot::eval_leaf_decay_loot(id, r, g_rt_leaf_loot);
    for &ds in g_rt_leaf_loot {
        if !item::is_empty(ds) {
            out_drops.push(LeafDrop { x: x, y: y, z: z, item_id: ds.item_id, count: ds.count, dim: dim });
        }
    }
    world::set_block_dim(w, dim, x, y, z, blocks::AIR);
    return true;
}

// Recompute leaf distance states in a bounded radius around a broken log without accelerating decay.
// Uses bounded SPFA-style relaxation (re-enqueuing already-visited leaves whenever a neighbor's distance
// changes, deduplicating only against pending queue entries) so mutually adjacent leaves converge to
// their true distance (or 7) instead of freezing at distance=3..6.
// Leaves whose distance reaches 7 then decay strictly via random_tick_speed.
fn notify_log_broken(w: world::World&, dim: i32, sx: i32, sy: i32, sz: i32) {
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    g_rt_log_break_q.clear();
    for d in 6 {
        let nx = sx + dx6[d];
        let ny = sy + dy6[d];
        let nz = sz + dz6[d];
        let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
        if ok && blocks::is_leaves(nb) {
            g_rt_log_break_q.push(LeafNode { x: nx, y: ny, z: nz, dist: 1 });
        }
    }
    var head: i64 = 0;
    while head < g_rt_log_break_q.len && head < MAX_LEAF_RELAX_OPS {
        let cur = g_rt_log_break_q[head];
        head++;
        let old_id, ok = world::get_block_if_loaded_dim(w, dim, cur.x, cur.y, cur.z);
        if !ok || !blocks::is_leaves(old_id) { continue; }
        let new_id = update_leaf_distance_dim(w, dim, cur.x, cur.y, cur.z);
        if new_id != old_id && g_rt_log_break_q.len < MAX_LEAF_RELAX_OPS {
            for d in 6 {
                if g_rt_log_break_q.len >= MAX_LEAF_RELAX_OPS { break; }
                let nx = cur.x + dx6[d];
                let ny = cur.y + dy6[d];
                let nz = cur.z + dz6[d];
                let adx = if nx > sx { nx - sx } else { sx - nx };
                let ady = if ny > sy { ny - sy } else { sy - ny };
                let adz = if nz > sz { nz - sz } else { sz - nz };
                let manh = adx + ady + adz;
                if manh == 0 || manh > 6 { continue; }
                let nb, nok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
                if nok && blocks::is_leaves(nb) {
                    var queued = false;
                    var qi: i64 = head;
                    while qi < g_rt_log_break_q.len {
                        let prev = g_rt_log_break_q[qi];
                        if prev.x == nx && prev.y == ny && prev.z == nz {
                            queued = true;
                            break;
                        }
                        qi++;
                    }
                    if !queued {
                        g_rt_log_break_q.push(LeafNode { x: nx, y: ny, z: nz, dist: manh as u8 });
                    }
                }
            }
        }
    }
}

// Gradually decay queued unsupported leaves with natural vanilla-like staggering.
fn tick_pending_leaves(w: world::World&, r: rng&, budget: i32, out_drops: LeafDrop[>..]&) {
    var checks = budget;
    if checks <= 0 || g_pending_leaves.len == 0 { return; }
    while checks > 0 && g_pending_leaves.len > 0 {
        checks--;
        let idx = r.rand_int(g_pending_leaves.len);
        let pl = g_pending_leaves[idx];
        // Stagger decay so canopy disappears gradually over ~5-15s rather than all in one tick.
        if r.rand_int(3) != 0 { continue; }
        let _ = try_decay_leaf_dim(w, pl.dim, r, pl.x, pl.y, pl.z, out_drops);
        let last = g_pending_leaves.len - 1;
        if idx != last {
            g_pending_leaves[idx] = g_pending_leaves[last];
        }
        let _ = g_pending_leaves.pop();
    }
}

// Vanilla WeatheringCopper oxidation:
// 64/1125 initial roll, 9x9x9 Manhattan-distance <= 4 neighbor weighting, younger-neighbor abort,
// 0.75 modifier at stage 0, waxed_* immunity.
fn try_oxidize_copper_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, id: u16, name: const u8[:]) -> bool {
    let stage = copper_oxidation_stage(name);
    if stage < 0 || stage >= 3 { return false; }
    if r.rand_int(COPPER_OXIDIZE_DEN) >= COPPER_OXIDIZE_NUM { return false; }

    var same_age:  i32 = 0;
    var older_age: i32 = 0;
    var dy:        i32 = -4;
    while dy <= 4 {
        let ady = if dy < 0 { -dy } else { dy };
        var dz: i32 = -4;
        while dz <= 4 {
            let adz = if dz < 0 { -dz } else { dz };
            if ady + adz <= 4 {
                var dx: i32 = -4;
                while dx <= 4 {
                    let adx = if dx < 0 { -dx } else { dx };
                    let manh = adx + ady + adz;
                    if manh > 0 && manh <= 4 {
                        let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx, y + dy, z + dz);
                        if ok && !blocks::is_air_like(nb) {
                            g_rt_name_buf.clear();
                            blocks::append_name(nb, g_rt_name_buf);
                            let nb_stage = copper_oxidation_stage(g_rt_name_buf);
                            if nb_stage >= 0 {
                                if nb_stage < stage { return false; }
                                if nb_stage > stage {
                                    older_age++;
                                } else {
                                    same_age++;
                                }
                            }
                        }
                    }
                    dx++;
                }
            }
            dz++;
        }
        dy++;
    }

    let f:        f64 = ((older_age + 1) as f64) / (older_age + same_age + 1);
    let modifier: f64 = if stage == 0 { 0.75 } else { 1.0 };
    let chance:   f64 = f * f * modifier;
    let roll:     f64 = r.rand_int(1000000) / 1000000.0;
    if roll >= chance { return false; }

    let next_id, ok_next = next_copper_state(id, name);
    if !ok_next || next_id == id { return false; }
    world::set_block_dim(w, dim, x, y, z, next_id);
    return true;
}

// Vanilla GrowingPlantHeadBlock (weeping_vines, twisting_vines, cave_vines):
// age < 25, 10% chance per random tick, grows into air (down for weeping/cave, up for twisting).
fn try_grow_vine_head_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, id: u16, name: const u8[:]) -> bool {
    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let age, aok = parse_uint_after(g_rt_state_buf, "age=");
    if !aok || age >= 25 { return false; }
    if r.rand_int(10) != 0 { return false; }

    let is_twisting = name == "minecraft:twisting_vines";
    let is_cave = name == "minecraft:cave_vines";
    let ty = if is_twisting { y + 1 } else { y - 1 };
    if ty < chunk::MIN_Y || ty > chunk::MAX_Y { return false; }
    let target, tok = world::get_block_if_loaded_dim(w, dim, x, ty, z);
    if !tok || !blocks::is_air_like(target) { return false; }

    // Replace current head with matching plant body
    var plant_id: u16 = blocks::AIR;
    if is_twisting {
        plant_id = blocks::id_by_name("minecraft:twisting_vines_plant");
    } else if is_cave {
        let has_berries = has_sub(g_rt_state_buf, "berries=true");
        let pstr = if has_berries { "minecraft:cave_vines_plant[berries=true]" } else { "minecraft:cave_vines_plant[berries=false]" };
        let pid = blocks::id_by_state_str(pstr);
        if pid >= 0 { plant_id = pid as u16; }
    } else {
        plant_id = blocks::id_by_name("minecraft:weeping_vines_plant");
    }
    if plant_id == blocks::AIR { return false; }

    // Construct new head at target with age + 1
    g_rt_out_buf.clear();
    if is_cave {
        let next_berries = r.rand_int(9) == 0;
        format(g_rt_out_buf, "minecraft:cave_vines[age=", age + 1, ",berries=", if next_berries { "true" } else { "false" }, "]");
    } else {
        format(g_rt_out_buf, name, "[age=", age + 1, "]");
    }
    let head_id = blocks::id_by_state_str(g_rt_out_buf);
    if head_id < 0 { return false; }

    world::set_block_dim(w, dim, x, y, z, plant_id);
    world::set_block_dim(w, dim, x, ty, z, head_id as u16);
    return true;
}

// Vanilla VineBlock random tick: 1/4 chance, max 4 vines in 9x3x9 box, downward/horizontal spread.
fn try_spread_vine_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32, id: u16) -> bool {
    if r.rand_int(4) != 0 { return false; }
    let vine_base = blocks::id_by_name("minecraft:vine");
    if vine_base == blocks::AIR { return false; }

    // Density check: at most 4 vines in 9x3x9 around (x, y, z)
    var count: i32 = 0;
    var dy:    i32 = -1;
    while dy <= 1 {
        var dz: i32 = -4;
        while dz <= 4 {
            var dx: i32 = -4;
            while dx <= 4 {
                let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx, y + dy, z + dz);
                if ok && !blocks::is_air_like(nb) {
                    g_rt_name_buf.clear();
                    blocks::append_name(nb, g_rt_name_buf);
                    if g_rt_name_buf == "minecraft:vine" {
                        count++;
                        if count >= 5 { return false; }
                    }
                }
                dx++;
            }
            dz++;
        }
        dy++;
    }

    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let has_e = has_sub(g_rt_state_buf, "east=true");
    let has_n = has_sub(g_rt_state_buf, "north=true");
    let has_s = has_sub(g_rt_state_buf, "south=true");
    let has_w = has_sub(g_rt_state_buf, "west=true");

    let dir = r.rand_int(6) as i32; // 0=down, 1=up, 2=north, 3=south, 4=east, 5=west
    if dir == 0 && y > chunk::MIN_Y {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if !bok || !blocks::is_air_like(below) { return false; }
        let ne = has_e && r.rand_int(2) == 0;
        let nn = has_n && r.rand_int(2) == 0;
        let ns = has_s && r.rand_int(2) == 0;
        let nw = has_w && r.rand_int(2) == 0;
        if !ne && !nn && !ns && !nw { return false; }
        g_rt_out_buf.clear();
        format(
            g_rt_out_buf,
            "minecraft:vine[east=", if ne { "true" } else { "false" },
            ",north=", if nn { "true" } else { "false" },
            ",south=", if ns { "true" } else { "false" },
            ",up=false,west=", if nw { "true" } else { "false" }, "]",
        );
        let nid = blocks::id_by_state_str(g_rt_out_buf);
        if nid >= 0 {
            world::set_block_dim(w, dim, x, y - 1, z, nid as u16);
            return true;
        }
        return false;
    }

    // Horizontal spread onto an adjacent air block supported by a solid face
    if dir >= 2 {
        let hdx: i32[4] = [0, 0, 1, -1];
        let hdz: i32[4] = [-1, 1, 0, 0];
        let nx = x + hdx[dir - 2];
        let nz = z + hdz[dir - 2];
        let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, y, nz);
        if !ok || !blocks::is_air_like(nb) { return false; }
        let s_e, eok = world::get_block_if_loaded_dim(w, dim, nx + 1, y, nz);
        let s_n, nok = world::get_block_if_loaded_dim(w, dim, nx, y, nz - 1);
        let s_s, sok = world::get_block_if_loaded_dim(w, dim, nx, y, nz + 1);
        let s_w, wok = world::get_block_if_loaded_dim(w, dim, nx - 1, y, nz);
        let ae = eok && blocks::is_solid(s_e);
        let an = nok && blocks::is_solid(s_n);
        let as_ = sok && blocks::is_solid(s_s);
        let aw = wok && blocks::is_solid(s_w);
        if !ae && !an && !as_ && !aw { return false; }
        g_rt_out_buf.clear();
        format(
            g_rt_out_buf,
            "minecraft:vine[east=", if ae { "true" } else { "false" },
            ",north=", if an { "true" } else { "false" },
            ",south=", if as_ { "true" } else { "false" },
            ",up=false,west=", if aw { "true" } else { "false" }, "]",
        );
        let nid = blocks::id_by_state_str(g_rt_out_buf);
        if nid >= 0 {
            world::set_block_dim(w, dim, nx, y, nz, nid as u16);
            return true;
        }
    }
    return false;
}

// Vanilla BuddingAmethystBlock random tick: 1/5 chance, random 1 of 6 faces,
// air/water -> small_amethyst_bud -> medium -> large -> amethyst_cluster.
fn try_grow_amethyst_bud_dim(w: world::World&, dim: i32, r: rng&, x: i32, y: i32, z: i32) -> bool {
    if r.rand_int(5) != 0 { return false; }
    let dx6: i32[6] = [0, 0, 0, 0, 1, -1];
    let dy6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dz6: i32[6] = [0, 0, -1, 1, 0, 0];
    let d = r.rand_int(6) as i32;
    let nx = x + dx6[d];
    let ny = y + dy6[d];
    let nz = z + dz6[d];
    if ny < chunk::MIN_Y || ny > chunk::MAX_Y { return false; }
    let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
    if !ok { return false; }

    let fname = dir_name_6(d);
    if blocks::is_air_like(nb) || nb == blocks::WATER {
        let wl = if nb == blocks::WATER { "true" } else { "false" };
        g_rt_out_buf.clear();
        format(g_rt_out_buf, "minecraft:small_amethyst_bud[facing=", fname, ",waterlogged=", wl, "]");
        let nid = blocks::id_by_state_str(g_rt_out_buf);
        if nid >= 0 {
            world::set_block_dim(w, dim, nx, ny, nz, nid as u16);
            return true;
        }
        return false;
    }

    g_rt_name_buf.clear();
    blocks::append_name(nb, g_rt_name_buf);
    let next_stage = amethyst_next_stage_name(g_rt_name_buf);
    if next_stage.len == 0 { return false; }
    g_rt_state_buf.clear();
    blocks::append_canonical_state(nb, g_rt_state_buf);
    g_rt_aux_buf.clear();
    format(g_rt_aux_buf, "facing=", fname);
    if !has_sub(g_rt_state_buf, g_rt_aux_buf) { return false; }
    let wl = if has_sub(g_rt_state_buf, "waterlogged=true") { "true" } else { "false" };
    g_rt_out_buf.clear();
    format(g_rt_out_buf, next_stage, "[facing=", fname, ",waterlogged=", wl, "]");
    let nid = blocks::id_by_state_str(g_rt_out_buf);
    if nid >= 0 {
        world::set_block_dim(w, dim, nx, ny, nz, nid as u16);
        return true;
    }
    return false;
}
