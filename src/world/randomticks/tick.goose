// Random tick per-block execution and Overworld loaded-chunk driver.
namespace randomticks;

import std;
import os;
import gameplay.blocks;
import gameplay.item;
import gameplay.loot;
import world.chunk;
import world.weather;
import world.world;
import world.randomticks.helpers;
import world.randomticks.growth;

const MAX_PENDING_LEAVES:         i64 = 2048;
const RANDOM_TICK_WORK_BUDGET_NS: i64 = 4000000; // 4ms hard cap per tick
const DEFAULT_SIM_DISTANCE:       i32 = 8;       // 8-chunk Chebyshev radius around online players

struct PlayerChunk {
    cx: i32 = 0,
    cz: i32 = 0,
}

var g_pending_leaves: PendingLeaf[>..] = [];
var g_rt_cursor:      i64              = 0;
var g_lcg_rand_value: u32              = 0x12345678;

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

    var rolled: item::ItemStack[>..] = [];
    loot::eval_leaf_decay_loot(id, r, rolled);
    for &ds in rolled {
        if !item::is_empty(ds) {
            out_drops.push(LeafDrop { x: x, y: y, z: z, item_id: ds.item_id, count: ds.count });
        }
    }
    world::set_block_dim(w, dim, x, y, z, blocks::AIR);
    return true;
}

// Recompute leaf distance states in a bounded radius around a broken log without accelerating decay.
// Leaves whose distance reaches 7 then decay strictly via random_tick_speed.
fn notify_log_broken(w: world::World&, dim: i32, sx: i32, sy: i32, sz: i32) {
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var q: LeafNode[>..] = [];
    for d in 6 {
        let nx = sx + dx6[d];
        let ny = sy + dy6[d];
        let nz = sz + dz6[d];
        let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
        if ok && blocks::is_leaves(nb) {
            q.push(LeafNode { x: nx, y: ny, z: nz, dist: 1 });
        }
    }
    var head: i64 = 0;
    while head < q.len && head < 512 {
        let cur = q[head];
        head++;
        let old_id, ok = world::get_block_if_loaded_dim(w, dim, cur.x, cur.y, cur.z);
        if !ok || !blocks::is_leaves(old_id) { continue; }
        let new_id = update_leaf_distance_dim(w, dim, cur.x, cur.y, cur.z);
        if new_id != old_id && cur.dist < 7 && q.len < 512 {
            for d in 6 {
                let nx = cur.x + dx6[d];
                let ny = cur.y + dy6[d];
                let nz = cur.z + dz6[d];
                let nb, nok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
                if nok && blocks::is_leaves(nb) {
                    var seen = false;
                    for &prev in q {
                        if prev.x == nx && prev.y == ny && prev.z == nz {
                            seen = true;
                            break;
                        }
                    }
                    if !seen {
                        q.push(LeafNode { x: nx, y: ny, z: nz, dist: cur.dist + 1 });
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
                            var nb_name: u8[>..] = [];
                            blocks::append_name(nb, nb_name);
                            let nb_stage = copper_oxidation_stage(nb_name);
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
    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let age, aok = parse_uint_after(st, "age=");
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
        let has_berries = has_sub(st, "berries=true");
        let pstr = if has_berries { "minecraft:cave_vines_plant[berries=true]" } else { "minecraft:cave_vines_plant[berries=false]" };
        let pid = blocks::id_by_state_str(pstr);
        if pid >= 0 { plant_id = pid as u16; }
    } else {
        plant_id = blocks::id_by_name("minecraft:weeping_vines_plant");
    }
    if plant_id == blocks::AIR { return false; }

    // Construct new head at target with age + 1
    var next_head: u8[>..] = [];
    if is_cave {
        let next_berries = r.rand_int(9) == 0;
        format(next_head, "minecraft:cave_vines[age=", age + 1, ",berries=", if next_berries { "true" } else { "false" }, "]");
    } else {
        format(next_head, name, "[age=", age + 1, "]");
    }
    let head_id = blocks::id_by_state_str(next_head);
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
                    var nname: u8[>..] = [];
                    blocks::append_name(nb, nname);
                    if nname == "minecraft:vine" {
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

    var st: u8[>..] = [];
    blocks::append_canonical_state(id, st);
    let has_e = has_sub(st, "east=true");
    let has_n = has_sub(st, "north=true");
    let has_s = has_sub(st, "south=true");
    let has_w = has_sub(st, "west=true");

    let dir = r.rand_int(6) as i32; // 0=down, 1=up, 2=north, 3=south, 4=east, 5=west
    if dir == 0 && y > chunk::MIN_Y {
        let below, bok = world::get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if !bok || !blocks::is_air_like(below) { return false; }
        let ne = has_e && r.rand_int(2) == 0;
        let nn = has_n && r.rand_int(2) == 0;
        let ns = has_s && r.rand_int(2) == 0;
        let nw = has_w && r.rand_int(2) == 0;
        if !ne && !nn && !ns && !nw { return false; }
        var nst: u8[>..] = [];
        format(
            nst,
            "minecraft:vine[east=", if ne { "true" } else { "false" },
            ",north=", if nn { "true" } else { "false" },
            ",south=", if ns { "true" } else { "false" },
            ",up=false,west=", if nw { "true" } else { "false" }, "]",
        );
        let nid = blocks::id_by_state_str(nst);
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
        var nst: u8[>..] = [];
        format(
            nst,
            "minecraft:vine[east=", if ae { "true" } else { "false" },
            ",north=", if an { "true" } else { "false" },
            ",south=", if as_ { "true" } else { "false" },
            ",up=false,west=", if aw { "true" } else { "false" }, "]",
        );
        let nid = blocks::id_by_state_str(nst);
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
        var nst: u8[>..] = [];
        format(nst, "minecraft:small_amethyst_bud[facing=", fname, ",waterlogged=", wl, "]");
        let nid = blocks::id_by_state_str(nst);
        if nid >= 0 {
            world::set_block_dim(w, dim, nx, ny, nz, nid as u16);
            return true;
        }
        return false;
    }

    var nb_name: u8[>..] = [];
    blocks::append_name(nb, nb_name);
    let next_stage = amethyst_next_stage_name(nb_name);
    if next_stage.len == 0 { return false; }
    var nb_st: u8[>..] = [];
    blocks::append_canonical_state(nb, nb_st);
    var expected_facing: u8[>..] = [];
    format(expected_facing, "facing=", fname);
    if !has_sub(nb_st, expected_facing) { return false; }
    let wl = if has_sub(nb_st, "waterlogged=true") { "true" } else { "false" };
    var nst: u8[>..] = [];
    format(nst, next_stage, "[facing=", fname, ",waterlogged=", wl, "]");
    let nid = blocks::id_by_state_str(nst);
    if nid >= 0 {
        world::set_block_dim(w, dim, nx, ny, nz, nid as u16);
        return true;
    }
    return false;
}

fn tick_block_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, out_drops: LeafDrop[>..]&) {
    let id, ok = world::get_block_if_loaded(w, x, y, z);
    if !ok { return; }
    tick_block_state_collect_drops(w, r, x, y, z, id, out_drops);
}

// The driver already knows the loaded chunk. Reuse its sampled state without
// another world lookup; retain exactly the same random draws and mutations.
fn tick_block_state_collect_drops(w: world::World&, r: rng&, x: i32, y: i32, z: i32, id: u16, out_drops: LeafDrop[>..]&) {
    if id == blocks::STONE || id == blocks::DIRT || id == blocks::BEDROCK || blocks::is_air_like(id) { return; }

    let is_grass = id == blocks::GRASS_BLOCK || id == blocks::GRASS_BLOCK - 1;
    let is_mycel = id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1;
    if is_grass || is_mycel {
        if !can_be_grass_at(w, x, y, z) {
            world::set_block(w, x, y, z, blocks::DIRT);
            return;
        }
        let light_above = effective_light(w, x, y + 1, z);
        // Spread grass/mycelium only when source light >= 9
        if light_above >= 9 {
            let spread_base = if is_mycel { blocks::MYCELIUM } else { blocks::GRASS_BLOCK };
            for _ in 4 {
                let nx = x + (r.rand_int(3) as i32) - 1;
                let ny = y + (r.rand_int(5) as i32) - 3;
                let nz = z + (r.rand_int(3) as i32) - 1;
                let nb, nb_ok = world::get_block_if_loaded(w, nx, ny, nz);
                if nb_ok && nb == blocks::DIRT && can_be_grass_at(w, nx, ny, nz) {
                    let nabove, na_ok = world::get_block_if_loaded(w, nx, ny + 1, nz);
                    if na_ok && !blocks::is_fluid(nabove) {
                        let placed = if is_snowy_top(nabove) { spread_base - 1 } else { spread_base };
                        world::set_block(w, nx, ny, nz, placed);
                    }
                }
            }
        }
    } else if blocks::is_leaves(id) {
        // Decay unsupported non-persistent leaves (distance == 7 && !persistent) and emit vanilla loot drops.
        let _ = try_decay_leaf_dim(w, world::DIM_OVERWORLD, r, x, y, z, out_drops);
    } else if id == blocks::WATER {
        // Cold-biome water source freezing into ice (exposed to sky, block_light < 10, adjacent non-water edge)
        let cx = world::floor_div16(x);
        let cz = world::floor_div16(z);
        let cidx = world::find_chunk(w, cx, cz);
        if cidx >= 0 {
            let biome = chunk::get_biome_3d(w.chunks[cidx], x - cx * 16, y, z - cz * 16);
            if is_cold_biome(biome) && world::get_block_light_if_loaded(w, x, y, z) < 10 {
                let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
                if aok && blocks::is_air_like(above) && is_exposed_to_sky(w, x, y + 1, z) {
                    let dx4: i32[4] = [1, -1, 0, 0];
                    let dz4: i32[4] = [0, 0, 1, -1];
                    var has_edge = false;
                    for d in 4 {
                        let nb, nok = world::get_block_if_loaded(w, x + dx4[d], y, z + dz4[d]);
                        if nok && !blocks::is_water(nb) {
                            has_edge = true;
                            break;
                        }
                    }
                    if has_edge {
                        world::set_block(w, x, y, z, blocks::ICE);
                    }
                }
            }
        }
    } else if id == blocks::ICE {
        // Vanilla IceBlock.randomTick: block light > 11 - opacity (11 - 1 = 10 -> >= 11).
        let opacity = blocks::light_opacity(id) as i32;
        let bl = block_light_with_fallback_dim(w, world::DIM_OVERWORLD, x, y, z);
        if bl > 11 - opacity {
            world::set_block(w, x, y, z, blocks::WATER);
        }
    } else if is_snow_layer(id) {
        // Vanilla SnowLayerBlock.randomTick: block light > 11 melts all snow layer depths (1..8) to air.
        let bl = block_light_with_fallback_dim(w, world::DIM_OVERWORLD, x, y, z);
        if bl > 11 {
            world::set_block(w, x, y, z, blocks::AIR);
        }
    } else if id >= blocks::FARMLAND && id <= blocks::FARMLAND + 7 {
        let moisture = (id - blocks::FARMLAND) as i32;
        let raining_here = w.weather_state.phase != weather::Phase.Clear && is_exposed_to_sky(w, x, y + 1, z);
        if has_nearby_water(w, x, y, z) || raining_here {
            if moisture < 7 {
                world::set_block(w, x, y, z, blocks::FARMLAND + 7);
            }
        } else if moisture > 0 {
            world::set_block(w, x, y, z, blocks::FARMLAND + ((moisture - 1) as u16));
        } else {
            let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
            if aok {
                var aname: u8[>..] = [];
                blocks::append_name(above, aname);
                if !is_crop_name(aname) {
                    world::set_block(w, x, y, z, blocks::DIRT);
                }
            }
        }
    } else if is_sugar_cane_state(id) || is_cactus_state(id) {
        let is_cane = is_sugar_cane_state(id);
        let base_id = if is_cane { blocks::SUGAR_CANE } else { blocks::CACTUS };
        let above, aok = world::get_block_if_loaded(w, x, y + 1, z);
        if aok && blocks::is_air_like(above) {
            var h: i32 = 1;
            while h < 3 {
                let below, bok = world::get_block_if_loaded(w, x, y - h, z);
                let same = if is_cane { is_sugar_cane_state(below) } else { is_cactus_state(below) };
                if !bok || !same { break; }
                h++;
            }
            if h < 3 && (is_cane || !is_cactus_crowded_at(w, x, y + 1, z)) && r.rand_int(4) == 0 {
                world::set_block(w, x, y + 1, z, base_id);
            }
        }
    } else {
        var bname: u8[>..] = [];
        blocks::append_name(id, bname);
        if is_crop_name(bname) {
            let l0 = effective_light(w, x, y, z);
            let l1 = effective_light(w, x, y + 1, z);
            let light = if l0 > l1 { l0 } else { l1 };
            if light < 9 { return; }
            let below, bok = world::get_block_if_loaded(w, x, y - 1, z);
            if !bok || below < blocks::FARMLAND || below > blocks::FARMLAND + 7 { return; }
            let moisture = (below - blocks::FARMLAND) as i32;
            let chance: i64 = if moisture > 0 { 2 } else { 6 };
            if r.rand_int(chance) != 0 { return; }
            let max_age: i32 = if bname == "minecraft:beetroots" { 3 } else { 7 };
            let next_crop, ok_crop = advance_crop_age(id, max_age);
            if ok_crop && next_crop != id {
                world::set_block(w, x, y, z, next_crop);
            }
        } else if is_growable_sapling(bname) {
            let l0 = effective_light(w, x, y, z);
            let l1 = effective_light(w, x, y + 1, z);
            let light = if l0 > l1 { l0 } else { l1 };
            if light < 9 { return; }
            if r.rand_int(7) != 0 { return; }
            var st: u8[>..] = [];
            blocks::append_canonical_state(id, st);
            if has_sub(st, "stage=0") {
                var next_st: u8[>..] = [];
                format(next_st, bname, "[stage=1]");
                let nid = blocks::id_by_state_str(next_st);
                if nid >= 0 {
                    world::set_block(w, x, y, z, nid as u16);
                }
            } else {
                let _ = try_grow_sapling_tree(w, r, x, y, z, bname);
            }
        } else if bname == "minecraft:fire" || bname == "minecraft:soul_fire" {
            let is_soul = bname == "minecraft:soul_fire";
            let below_fire, bf_ok = world::get_block_if_loaded(w, x, y - 1, z);
            let infiniburn = bf_ok && (if is_soul { is_soul_fire_base(below_fire) } else { is_infiniburn_block(below_fire) });
            // Rain extinguishes non-infiniburn fire exposed to the sky.
            if !is_soul && !infiniburn && w.weather_state.phase != weather::Phase.Clear && is_exposed_to_sky(w, x, y, z) {
                world::set_block(w, x, y, z, blocks::AIR);
                return;
            }
            if !is_soul {
                let fire_id = blocks::id_by_name("minecraft:fire");
                if fire_id != blocks::AIR {
                    for _ in 4 {
                        let nx = x + (r.rand_int(3) as i32) - 1;
                        let ny = y + (r.rand_int(3) as i32) - 1;
                        let nz = z + (r.rand_int(3) as i32) - 1;
                        let nb, nb_ok = world::get_block_if_loaded(w, nx, ny, nz);
                        if !nb_ok || !blocks::is_air_like(nb) { continue; }
                        let below, bok = world::get_block_if_loaded(w, nx, ny - 1, nz);
                        if !bok { continue; }
                        var below_name: u8[>..] = [];
                        blocks::append_name(below, below_name);
                        if is_flammable(below_name) && r.rand_int(20) < 3 {
                            world::set_block(w, nx, ny, nz, fire_id);
                        }
                    }
                }
            }
            if !infiniburn && r.rand_int(5) == 0 {
                world::set_block(w, x, y, z, blocks::AIR);
            }
        } else if bname == "minecraft:brown_mushroom" || bname == "minecraft:red_mushroom" {
            if effective_light(w, x, y + 1, z) >= 13 { return; }
            if r.rand_int(25) != 0 { return; }
            let nx = x + (r.rand_int(5) as i32) - 2;
            let ny = y + (r.rand_int(3) as i32) - 1;
            let nz = z + (r.rand_int(5) as i32) - 2;
            let nb, nb_ok = world::get_block_if_loaded(w, nx, ny, nz);
            if !nb_ok || !blocks::is_air_like(nb) { return; }
            let below, bok = world::get_block_if_loaded(w, nx, ny - 1, nz);
            if !bok { return; }
            var below_name: u8[>..] = [];
            blocks::append_name(below, below_name);
            if is_mushroom_soil(below_name) {
                world::set_block(w, nx, ny, nz, id);
            }
        } else if is_sculk_block(bname) {
            // Vanilla 26.3: sculk blocks do not random-tick (spread occurs only via sculk_catalyst charges).
            return;
        } else if bname == "minecraft:budding_amethyst" {
            let _ = try_grow_amethyst_bud_dim(w, world::DIM_OVERWORLD, r, x, y, z);
        } else if bname == "minecraft:vine" {
            let _ = try_spread_vine_dim(w, world::DIM_OVERWORLD, r, x, y, z, id);
        } else if bname == "minecraft:weeping_vines" || bname == "minecraft:twisting_vines" || bname == "minecraft:cave_vines" {
            let _ = try_grow_vine_head_dim(w, world::DIM_OVERWORLD, r, x, y, z, id, bname);
        } else if copper_oxidation_stage(bname) >= 0 {
            let _ = try_oxidize_copper_dim(w, world::DIM_OVERWORLD, r, x, y, z, id, bname);
        }
    }
}

fn tick_block_dim_collect_drops(
    w:         world::World&,
    dim:       i32,
    r:         rng&,
    x:         i32,
    y:         i32,
    z:         i32,
    out_drops: LeafDrop[>..]&,
) {
    if dim == world::DIM_OVERWORLD {
        tick_block_collect_drops(w, r, x, y, z, out_drops);
        return;
    }
    let id, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || blocks::is_air_like(id) { return; }
    if blocks::is_leaves(id) {
        let _ = try_decay_leaf_dim(w, dim, r, x, y, z, out_drops);
    } else if id == blocks::ICE {
        let opacity = blocks::light_opacity(id) as i32;
        let bl = block_light_with_fallback_dim(w, dim, x, y, z);
        if bl > 11 - opacity {
            let melted = if dim == world::DIM_NETHER { blocks::AIR } else { blocks::WATER };
            world::set_block_dim(w, dim, x, y, z, melted);
        }
    } else if is_snow_layer(id) {
        let bl = block_light_with_fallback_dim(w, dim, x, y, z);
        if bl > 11 {
            world::set_block_dim(w, dim, x, y, z, blocks::AIR);
        }
    } else {
        var bname: u8[>..] = [];
        blocks::append_name(id, bname);
        if is_sculk_block(bname) {
            return;
        } else if bname == "minecraft:budding_amethyst" {
            let _ = try_grow_amethyst_bud_dim(w, dim, r, x, y, z);
        } else if bname == "minecraft:vine" {
            let _ = try_spread_vine_dim(w, dim, r, x, y, z, id);
        } else if bname == "minecraft:weeping_vines" || bname == "minecraft:twisting_vines" || bname == "minecraft:cave_vines" {
            let _ = try_grow_vine_head_dim(w, dim, r, x, y, z, id, bname);
        } else if copper_oxidation_stage(bname) >= 0 {
            let _ = try_oxidize_copper_dim(w, dim, r, x, y, z, id, bname);
        }
    }
}

fn tick_block(w: world::World&, r: rng&, x: i32, y: i32, z: i32) {
    var unused: LeafDrop[>..] = [];
    tick_block_collect_drops(w, r, x, y, z, unused);
}

fn is_chunk_near_any_player(cx: i32, cz: i32, centers: const PlayerChunk[:], sim_dist: i32) -> bool {
    for i in centers.len {
        let dx = cx - centers[i].cx;
        let dz = cz - centers[i].cz;
        let adx = if dx < 0 { -dx } else { dx };
        let adz = if dz < 0 { -dz } else { dz };
        if adx <= sim_dist && adz <= sim_dist {
            return true;
        }
    }
    return false;
}

fn tick_world_near_players_collect_drops(
    w:         world::World&,
    r:         rng&,
    speed:     i32,
    centers:   const PlayerChunk[:],
    sim_dist:  i32,
    out_drops: LeafDrop[>..]&,
) {
    if speed <= 0 { return; }
    let t_start = clock_ns();
    let nchunks = w.chunks.len;
    if nchunks == 0 || centers.len == 0 { return; }
    let radius = if sim_dist > 0 { sim_dist } else { DEFAULT_SIM_DISTANCE };
    if g_rt_cursor >= nchunks { g_rt_cursor = 0; }
    var scanned: i64 = 0;
    var ci = g_rt_cursor;
    while scanned < nchunks {
        if scanned > 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
            break;
        }
        let dim = w.chunks[ci].dim;
        let cx = w.chunks[ci].cx;
        let cz = w.chunks[ci].cz;
        if is_chunk_near_any_player(cx, cz, centers, radius) {
            var exhausted = false;
            for sec in chunk::SECTIONS {
                let unif, ublk = chunk::is_section_uniform_block(w.chunks[ci], sec);
                if unif && blocks::is_air_like(ublk) { continue; }
                for sample in speed {
                    // High operator-configured speeds must not bypass the
                    // existing per-tick work budget inside a single section.
                    if speed > 64 && (sample & 63) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
                        exhausted = true;
                        break;
                    }
                    let lx, ly_off, lz = next_section_lcg_pos(g_lcg_rand_value);
                    let wy = chunk::MIN_Y + sec * 16 + ly_off;
                    let wx = cx * 16 + lx;
                    let wz = cz * 16 + lz;
                    tick_block_dim_collect_drops(w, dim, r, wx, wy, wz, out_drops);
                }
                if exhausted { break; }
            }
        }
        ci++;
        if ci >= nchunks { ci = 0; }
        scanned++;
    }
    g_rt_cursor = ci;
}

fn tick_world_collect_drops(w: world::World&, r: rng&, speed: i32, out_drops: LeafDrop[>..]&) {
    if speed <= 0 { return; }
    let t_start = clock_ns();
    let nchunks = w.chunks.len;
    if nchunks == 0 { return; }
    if g_rt_cursor >= nchunks { g_rt_cursor = 0; }
    var scanned: i64 = 0;
    var ci = g_rt_cursor;
    while scanned < nchunks {
        if scanned > 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
            break;
        }
        let dim = w.chunks[ci].dim;
        let cx = w.chunks[ci].cx;
        let cz = w.chunks[ci].cz;
        var exhausted = false;
        for sec in chunk::SECTIONS {
            let unif, ublk = chunk::is_section_uniform_block(w.chunks[ci], sec);
            if unif && blocks::is_air_like(ublk) { continue; }
            for sample in speed {
                if speed > 64 && (sample & 63) == 0 && (clock_ns() - t_start) >= RANDOM_TICK_WORK_BUDGET_NS {
                    exhausted = true;
                    break;
                }
                let lx, ly_off, lz = next_section_lcg_pos(g_lcg_rand_value);
                let wy = chunk::MIN_Y + sec * 16 + ly_off;
                let wx = cx * 16 + lx;
                let wz = cz * 16 + lz;
                tick_block_dim_collect_drops(w, dim, r, wx, wy, wz, out_drops);
            }
            if exhausted { break; }
        }
        ci++;
        if ci >= nchunks { ci = 0; }
        scanned++;
    }
    g_rt_cursor = ci;
}

fn tick_world(w: world::World&, r: rng&, speed: i32) {
    var unused: LeafDrop[>..] = [];
    tick_world_collect_drops(w, r, speed, unused);
}
