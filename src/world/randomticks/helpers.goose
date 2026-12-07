// Random tick constants, drop/BFS types, block/biome predicates, and neighborhood queries.
//
// Public invariants:
// - `DEFAULT_RANDOM_TICK_SPEED = 3`, `VANILLA_LCG_ADDEND = 1013904223`, copper oxidation base chance `64 / 1125`.
// - Leaf sapling lookup uses symbolic `item::id_by_name` and returns `ITEM_AIR` for unrecognized leaf states.
namespace randomticks;

import std;
import gameplay.blocks;
import gameplay.item;
import world.chunk;
import world.world;

const DEFAULT_RANDOM_TICK_SPEED: i32 = 3;
const VANILLA_LCG_ADDEND:        u64 = 1013904223;
const COPPER_OXIDIZE_NUM:        i64 = 64;
const COPPER_OXIDIZE_DEN:        i64 = 1125;

struct LeafDrop {
    x:       i32,
    y:       i32,
    z:       i32,
    item_id: u16,
    count:   u8,
    dim:     i32 = 0,
}

struct LeafNode {
    x:    i32,
    y:    i32,
    z:    i32,
    dist: u8,
}

struct PendingLeaf {
    dim: i32,
    x:   i32,
    y:   i32,
    z:   i32,
}

// Hoisted module-level scratch buffers reused across random ticks to eliminate per-tick heap allocations.
var g_rt_dispatch_name: u8[>..]       = [];
var g_rt_name_buf:      u8[>..]       = [];
var g_rt_state_buf:     u8[>..]       = [];
var g_rt_aux_buf:       u8[>..]       = [];
var g_rt_out_buf:       u8[>..]       = [];
var g_rt_bamboo_st:     u8[>..]       = [];
var g_rt_leaf_bfs_q:    LeafNode[>..] = [];

fn has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn ends_with(hay: const u8[:], suf: const u8[:]) -> bool {
    if suf.len == 0 || hay.len < suf.len { return false; }
    return hay[hay.len - suf.len..hay.len] == suf;
}

fn leaf_sapling_item_id(leaf_name: const u8[:]) -> u16 {
    if has_sub(leaf_name, "dark_oak_leaves") { return item::id_by_name("minecraft:dark_oak_sapling"); }
    if has_sub(leaf_name, "pale_oak_leaves") { return item::id_by_name("minecraft:pale_oak_sapling"); }
    if has_sub(leaf_name, "oak_leaves") { return item::id_by_name("minecraft:oak_sapling"); }
    if has_sub(leaf_name, "birch_leaves") { return item::id_by_name("minecraft:birch_sapling"); }
    if has_sub(leaf_name, "spruce_leaves") { return item::id_by_name("minecraft:spruce_sapling"); }
    if has_sub(leaf_name, "jungle_leaves") { return item::id_by_name("minecraft:jungle_sapling"); }
    if has_sub(leaf_name, "acacia_leaves") { return item::id_by_name("minecraft:acacia_sapling"); }
    if has_sub(leaf_name, "cherry_leaves") { return item::id_by_name("minecraft:cherry_sapling"); }
    if has_sub(leaf_name, "poplar_leaves") { return item::id_by_name("minecraft:poplar_sapling"); }
    if has_sub(leaf_name, "flowering_azalea_leaves") { return item::id_by_name("minecraft:flowering_azalea"); }
    if has_sub(leaf_name, "azalea_leaves") { return item::id_by_name("minecraft:azalea"); }
    if has_sub(leaf_name, "mangrove_leaves") { return item::id_by_name("minecraft:mangrove_propagule"); }
    return item::ITEM_AIR;
}

fn is_persistent_leaf(id: u16) -> bool {
    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    return has_sub(g_rt_state_buf, "persistent=true");
}

fn is_log_block(id: u16) -> bool {
    if id == blocks::OAK_LOG { return true; }
    if blocks::is_air_like(id) || !blocks::is_solid(id) { return false; }
    g_rt_name_buf.clear();
    blocks::append_name(id, g_rt_name_buf);
    if ends_with(g_rt_name_buf, "_log") || ends_with(g_rt_name_buf, "_wood") || ends_with(g_rt_name_buf, "_hyphae") {
        return true;
    }
    return g_rt_name_buf == "minecraft:crimson_stem" || g_rt_name_buf == "minecraft:stripped_crimson_stem" ||
           g_rt_name_buf == "minecraft:warped_stem" || g_rt_name_buf == "minecraft:stripped_warped_stem";
}

fn rt_is_overworld_wood_prefix(name: const u8[:]) -> bool {
    return starts_with(name, "minecraft:oak_")
        || starts_with(name, "minecraft:spruce_")
        || starts_with(name, "minecraft:birch_")
        || starts_with(name, "minecraft:jungle_")
        || starts_with(name, "minecraft:acacia_")
        || starts_with(name, "minecraft:dark_oak_")
        || starts_with(name, "minecraft:mangrove_")
        || starts_with(name, "minecraft:cherry_")
        || starts_with(name, "minecraft:pale_oak_")
        || starts_with(name, "minecraft:bamboo_")
        || starts_with(name, "minecraft:poplar_");
}

fn is_flammable(name: const u8[:]) -> bool {
    if name.len == 0 || name == "minecraft:target" || name == "minecraft:cave_vines" { return false; }
    if has_sub(name, "crimson_") || has_sub(name, "warped_") { return false; }
    if ends_with(name, "_planks") || ends_with(name, "_log") || ends_with(name, "_wood")
        || ends_with(name, "_leaves") || ends_with(name, "_wool") || ends_with(name, "_wool_slab")
        || ends_with(name, "_carpet") {
        return true;
    }
    if rt_is_overworld_wood_prefix(name)
        && (ends_with(name, "_slab") || ends_with(name, "_fence") || ends_with(name, "_fence_gate")) {
        return true;
    }
    return name == "minecraft:bookshelf" || name == "minecraft:hay_block" || name == "minecraft:bamboo" ||
           name == "minecraft:dried_kelp_block" || name == "minecraft:bamboo_block" ||
           name == "minecraft:stripped_bamboo_block" || name == "minecraft:bamboo_mosaic" ||
           name == "minecraft:straw_bed" || name == "minecraft:red_shrub" ||
           name == "minecraft:short_grass" || name == "minecraft:tall_grass" ||
           name == "minecraft:vine" || name == "minecraft:tnt" ||
           name == "minecraft:coal_block" || name == "minecraft:composter" ||
           name == "minecraft:lectern" || name == "minecraft:scaffolding";
}

fn is_infiniburn_block(id: u16) -> bool {
    if id == blocks::NETHERRACK { return true; }
    g_rt_name_buf.clear();
    blocks::append_name(id, g_rt_name_buf);
    return g_rt_name_buf == "minecraft:netherrack" || g_rt_name_buf == "minecraft:magma_block";
}

fn is_soul_fire_base(id: u16) -> bool {
    if id == blocks::SOUL_SAND { return true; }
    g_rt_name_buf.clear();
    blocks::append_name(id, g_rt_name_buf);
    return g_rt_name_buf == "minecraft:soul_sand" || g_rt_name_buf == "minecraft:soul_soil";
}

fn is_exposed_to_sky_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if dim != world::DIM_OVERWORLD { return false; }
    let cx = world::floor_div16(x);
    let cz = world::floor_div16(z);
    let idx = world::find_chunk_dim(w, dim, cx, cz);
    if idx < 0 { return false; }
    let mb = chunk::motion_blocking_y(w.chunks[idx], x - cx * 16, z - cz * 16);
    return y > mb;
}

fn is_exposed_to_sky(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_exposed_to_sky_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_cold_biome(biome_id: u8) -> bool {
    g_rt_name_buf.clear();
    blocks::append_biome_name(biome_id, g_rt_name_buf);
    return has_sub(g_rt_name_buf, "snowy_") || has_sub(g_rt_name_buf, "frozen_") ||
           has_sub(g_rt_name_buf, "ice_spikes") || has_sub(g_rt_name_buf, "grove") ||
           has_sub(g_rt_name_buf, "jagged_peaks");
}

fn is_crop_name(name: const u8[:]) -> bool {
    return name == "minecraft:wheat" || name == "minecraft:carrots" ||
           name == "minecraft:potatoes" || name == "minecraft:beetroots";
}

fn is_growable_sapling(name: const u8[:]) -> bool {
    if !ends_with(name, "_sapling") { return false; }
    if name == "minecraft:bamboo_sapling" || has_sub(name, "potted_") { return false; }
    return true;
}

fn is_sugar_cane_state(id: u16) -> bool {
    return id >= blocks::SUGAR_CANE && id < blocks::SUGAR_CANE + 16;
}

fn is_cactus_state(id: u16) -> bool {
    return id >= blocks::CACTUS && id < blocks::CACTUS + 16;
}

fn is_cactus_crowded_at_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let dx4: i32[4] = [1, -1, 0, 0];
    let dz4: i32[4] = [0, 0, 1, -1];
    for d in 4 {
        let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx4[d], y, z + dz4[d]);
        if !ok { return true; }
        if blocks::is_solid(nb) || is_cactus_state(nb) { return true; }
    }
    return false;
}

fn is_cactus_crowded_at(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return is_cactus_crowded_at_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn is_mushroom_soil(name: const u8[:]) -> bool {
    return name == "minecraft:dirt" || name == "minecraft:podzol" || name == "minecraft:mycelium" ||
           name == "minecraft:crimson_nylium" || name == "minecraft:warped_nylium" ||
           name == "minecraft:coarse_dirt" || name == "minecraft:grass_block";
}

// Bounded 6-block BFS checking whether a leaf block is connected to a log within 6 blocks.
fn has_nearby_log_dim(w: world::World&, dim: i32, sx: i32, sy: i32, sz: i32) -> bool {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    g_rt_leaf_bfs_q.clear();
    g_rt_leaf_bfs_q.push(LeafNode { x: sx, y: sy, z: sz, dist: 0 });
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var head: i64 = 0;
    while head < g_rt_leaf_bfs_q.len && head < 512 {
        let cur = g_rt_leaf_bfs_q[head];
        head++;
        if cur.dist >= 6 { continue; }
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            if ny < min_y || ny > max_y { continue; }
            let nb, ok = world::get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if !ok { return true; } // unloaded neighbor: assume supported to avoid false decay
            if is_log_block(nb) { return true; }
            if blocks::is_leaves(nb) && cur.dist + 1 < 6 && g_rt_leaf_bfs_q.len < 512 {
                var seen = false;
                for &prev in g_rt_leaf_bfs_q {
                    if prev.x == nx && prev.y == ny && prev.z == nz {
                        seen = true;
                        break;
                    }
                }
                if !seen {
                    g_rt_leaf_bfs_q.push(LeafNode { x: nx, y: ny, z: nz, dist: cur.dist + 1 });
                }
            }
        }
    }
    return false;
}

fn has_nearby_log(w: world::World&, sx: i32, sy: i32, sz: i32) -> bool {
    return has_nearby_log_dim(w, world::DIM_OVERWORLD, sx, sy, sz);
}

fn has_nearby_water_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    var dz: i32 = -4;
    while dz <= 4 {
        var dx: i32 = -4;
        while dx <= 4 {
            var dy: i32 = 0;
            while dy <= 1 {
                let b, ok = world::get_block_if_loaded_dim(w, dim, x + dx, y + dy, z + dz);
                if ok && blocks::is_water(b) { return true; }
                dy++;
            }
            dx++;
        }
        dz++;
    }
    return false;
}

fn has_nearby_water(w: world::World&, x: i32, y: i32, z: i32) -> bool {
    return has_nearby_water_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn effective_light_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u8 {
    let sl = world::get_sky_light_if_loaded_dim(w, dim, x, y, z);
    let bl = world::get_block_light_if_loaded_dim(w, dim, x, y, z);
    return if sl > bl { sl } else { bl };
}

fn effective_light(w: world::World&, x: i32, y: i32, z: i32) -> u8 {
    return effective_light_dim(w, world::DIM_OVERWORLD, x, y, z);
}

fn starts_with(hay: const u8[:], pre: const u8[:]) -> bool {
    if pre.len == 0 || hay.len < pre.len { return false; }
    return hay[0..pre.len] == pre;
}

// Vanilla Minecraft Java chunk-section LCG block-index selection:
// randValue = randValue * 3 + 1013904223 (wrapping 32-bit);
// k = randValue >> 2; lx = k & 15, lz = (k >> 8) & 15, ly = (k >> 16) & 15.
fn next_section_lcg_pos(state: u32&) -> i32, i32, i32 {
    let next: u64 = ((state as u64) * 3 + VANILLA_LCG_ADDEND) & 0xFFFFFFFF;
    state = next as u32;
    let k = state >> 2;
    let lx = (k & 15) as i32;
    let lz = ((k >> 8) & 15) as i32;
    let ly = ((k >> 16) & 15) as i32;
    return lx, ly, lz;
}

fn wrhp_is_prop_boundary(st: const u8[:], idx: i64) -> bool {
    return idx == 0 || st[idx - 1] == '[' || st[idx - 1] == ',';
}

fn parse_uint_after(st: const u8[:], key_eq: const u8[:]) -> i32, bool {
    if key_eq.len == 0 || st.len <= key_eq.len { return 0, false; }
    var i: i64 = 0;
    while i + key_eq.len <= st.len {
        if wrhp_is_prop_boundary(st, i) && st[i..i + key_eq.len] == key_eq {
            var pos = i + key_eq.len;
            var val:    i32 = 0;
            var digits: i32 = 0;
            while pos < st.len && st[pos] >= '0' && st[pos] <= '9' {
                let digit: i32 = st[pos] - '0';
                if val > (2147483647 - digit) / 10 { return 0, false; }
                val = val * 10 + digit;
                digits++;
                pos++;
            }
            if digits > 0 { return val, true; }
            return 0, false;
        }
        i++;
    }
    return 0, false;
}

fn replace_state_prop(st: const u8[:], key_eq: const u8[:], new_val: const u8[:], out: u8[>..]&) -> bool {
    if key_eq.len == 0 || st.len <= key_eq.len { return false; }
    var i: i64 = 0;
    while i + key_eq.len <= st.len {
        if wrhp_is_prop_boundary(st, i) && st[i..i + key_eq.len] == key_eq {
            var end = i + key_eq.len;
            while end < st.len && st[end] != ',' && st[end] != ']' {
                end++;
            }
            out.append(st[..i + key_eq.len]);
            out.append(new_val);
            out.append(st[end..]);
            return true;
        }
        i++;
    }
    return false;
}

fn leaf_distance(id: u16) -> i32 {
    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    let d, ok = parse_uint_after(g_rt_state_buf, "distance=");
    if ok && d >= 1 && d <= 7 { return d; }
    return 7;
}

fn with_leaf_distance(id: u16, dist: i32) -> u16 {
    let clamped = if dist < 1 { 1 } else if dist > 7 { 7 } else { dist };
    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    g_rt_aux_buf.clear();
    format(g_rt_aux_buf, clamped);
    g_rt_out_buf.clear();
    if !replace_state_prop(g_rt_state_buf, "distance=", g_rt_aux_buf, g_rt_out_buf) { return id; }
    let nid = blocks::id_by_state_str(g_rt_out_buf);
    if nid >= 0 { return nid as u16; }
    return id;
}

// Vanilla LeavesBlock.updateDistance: min(7, min over 6 orthogonal neighbors of (log ? 1 : leaf.distance + 1)).
fn compute_leaf_distance_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i32 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var best: i32 = 7;
    for d in 6 {
        let ny = y + dy6[d];
        if ny < min_y || ny > max_y { continue; }
        let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx6[d], ny, z + dz6[d]);
        if !ok { return 1; } // unloaded neighbor: preserve leaf
        if is_log_block(nb) { return 1; }
        if blocks::is_leaves(nb) {
            let nd = leaf_distance(nb) + 1;
            if nd < best { best = nd; }
        }
    }
    return best;
}

fn update_leaf_distance_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> u16 {
    let id, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || !blocks::is_leaves(id) { return id; }
    let cur_d = leaf_distance(id);
    let new_d = compute_leaf_distance_dim(w, dim, x, y, z);
    if new_d != cur_d {
        let nid = with_leaf_distance(id, new_d);
        if nid != id {
            world::set_block_dim(w, dim, x, y, z, nid);
            return nid;
        }
    }
    return id;
}

fn is_snow_layer(id: u16) -> bool {
    return id >= blocks::SNOW && id <= blocks::SNOW + 7;
}

fn snow_layers(id: u16) -> i32 {
    if !is_snow_layer(id) { return 0; }
    return ((id - blocks::SNOW) as i32) + 1;
}

fn is_snowy_top(id: u16) -> bool {
    if is_snow_layer(id) || id == blocks::SNOW_BLOCK { return true; }
    g_rt_name_buf.clear();
    blocks::append_name(id, g_rt_name_buf);
    return g_rt_name_buf == "minecraft:powder_snow";
}

// Synchronizes grass_block/mycelium/podzol snowy property against the block directly above.
fn sync_snowy_dirt_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    if y < chunk::dim_min_y(dim) || y >= chunk::dim_max_y(dim) { return false; }
    let id, ok = world::get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok { return false; }
    let above, aok = world::get_block_if_loaded_dim(w, dim, x, y + 1, z);
    if !aok { return false; }
    let want_snowy = is_snowy_top(above);

    if id == blocks::GRASS_BLOCK || id == blocks::GRASS_BLOCK - 1 {
        let target = if want_snowy { blocks::GRASS_BLOCK - 1 } else { blocks::GRASS_BLOCK };
        if target != id {
            world::set_block_dim(w, dim, x, y, z, target);
            return true;
        }
        return false;
    }
    if id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1 {
        let target = if want_snowy { blocks::MYCELIUM - 1 } else { blocks::MYCELIUM };
        if target != id {
            world::set_block_dim(w, dim, x, y, z, target);
            return true;
        }
        return false;
    }
    g_rt_name_buf.clear();
    blocks::append_name(id, g_rt_name_buf);
    if g_rt_name_buf == "minecraft:podzol" {
        let target_id = blocks::id_by_state_str(
            if want_snowy { "minecraft:podzol[snowy=true]" } else { "minecraft:podzol[snowy=false]" },
        );
        if target_id >= 0 && (target_id as u16) != id {
            world::set_block_dim(w, dim, x, y, z, target_id as u16);
            return true;
        }
    }
    return false;
}

// Returns block light at (x, y, z), falling back to adjacent light_emission - 1 when chunk light hasn't flushed yet.
fn block_light_with_fallback_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i32 {
    let bl = world::get_block_light_if_loaded_dim(w, dim, x, y, z) as i32;
    if bl > 0 { return bl; }
    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];
    var best: i32 = 0;
    for d in 6 {
        let nb, ok = world::get_block_if_loaded_dim(w, dim, x + dx6[d], y + dy6[d], z + dz6[d]);
        if ok {
            let em = (blocks::light_emission(nb) as i32) - 1;
            if em > best { best = em; }
        }
    }
    return best;
}

// Vanilla WeatheringCopper oxidation stage:
// 0 = unaffected, 1 = exposed, 2 = weathered, 3 = oxidized, -1 = not weathering (including waxed_*).
fn copper_oxidation_stage(name: const u8[:]) -> i32 {
    if !starts_with(name, "minecraft:") { return -1; }
    if starts_with(name, "minecraft:waxed_") { return -1; }
    if !has_sub(name, "copper") && !has_sub(name, "lightning_rod") { return -1; }
    if name == "minecraft:copper_ore" || name == "minecraft:deepslate_copper_ore" ||
       name == "minecraft:raw_copper_block" || name == "minecraft:copper_torch" ||
       name == "minecraft:copper_wall_torch" {
        return -1;
    }
    if starts_with(name, "minecraft:oxidized_") { return 3; }
    if starts_with(name, "minecraft:weathered_") { return 2; }
    if starts_with(name, "minecraft:exposed_") { return 1; }
    return 0;
}

fn next_copper_state(id: u16, name: const u8[:]) -> u16, bool {
    let stage = copper_oxidation_stage(name);
    if stage < 0 || stage >= 3 { return id, false; }
    g_rt_aux_buf.clear();
    if name == "minecraft:copper_block" {
        g_rt_aux_buf.append("minecraft:exposed_copper");
    } else if stage == 0 {
        // minecraft:<base> -> minecraft:exposed_<base>
        g_rt_aux_buf.append("minecraft:exposed_");
        g_rt_aux_buf.append(name[10..]);
    } else if stage == 1 {
        // minecraft:exposed_<base> -> minecraft:weathered_<base>
        g_rt_aux_buf.append("minecraft:weathered_");
        g_rt_aux_buf.append(name[18..]);
    } else {
        // minecraft:weathered_<base> -> minecraft:oxidized_<base>
        g_rt_aux_buf.append("minecraft:oxidized_");
        g_rt_aux_buf.append(name[20..]);
    }

    g_rt_state_buf.clear();
    blocks::append_canonical_state(id, g_rt_state_buf);
    var bracket_pos: i64 = -1;
    for i in g_rt_state_buf.len {
        if g_rt_state_buf[i] == '[' {
            bracket_pos = i;
            break;
        }
    }
    if bracket_pos >= 0 {
        g_rt_out_buf.clear();
        g_rt_out_buf.append(g_rt_aux_buf);
        g_rt_out_buf.append(g_rt_state_buf[bracket_pos..]);
        let nid = blocks::id_by_state_str(g_rt_out_buf);
        if nid >= 0 { return nid as u16, true; }
        return id, false;
    }
    let nid = blocks::id_by_name(g_rt_aux_buf);
    if nid != blocks::AIR { return nid, true; }
    return id, false;
}

fn is_sculk_block(name: const u8[:]) -> bool {
    return name == "minecraft:sculk" || name == "minecraft:sculk_vein" ||
           name == "minecraft:sculk_catalyst" || name == "minecraft:sculk_sensor" ||
           name == "minecraft:calibrated_sculk_sensor" || name == "minecraft:sculk_shrieker";
}

fn amethyst_next_stage_name(name: const u8[:]) -> const u8[:] {
    if name == "minecraft:small_amethyst_bud" { return "minecraft:medium_amethyst_bud"; }
    if name == "minecraft:medium_amethyst_bud" { return "minecraft:large_amethyst_bud"; }
    if name == "minecraft:large_amethyst_bud" { return "minecraft:amethyst_cluster"; }
    return "";
}

fn dir_name_6(d: i32) -> const u8[:] {
    return match d {
        0 => "up",
        1 => "down",
        2 => "north",
        3 => "south",
        4 => "east",
        5 => "west",
        _ => "up",
    };
}
