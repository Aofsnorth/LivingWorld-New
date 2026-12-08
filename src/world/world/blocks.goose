// World Manager block queries, block mutation with lava/gravity/fluid/observer/support hooks,
// and safe spawn search.
//
// Public invariants:
// - `get_block_if_loaded*` and `get_*_light_if_loaded` never load or generate chunks; out-of-range Y (`< -64 || > 319`)
//   returns `(AIR, false)` / sky `0` below `-64` (`15` above `319`) / block light `0`.
// - `try_react_lava_at` inspects only the 5 non-DOWN loaded neighbors (UP, ±X, ±Z) before mutating lava to obsidian/cobblestone/basalt.
namespace world;

import std;
import gameplay.blocks;
import world.chunk;
import world.terrain;
import world.world.types;
import world.world.scheduler;
import world.world.chunks;
import world.world.support;

fn get_block(w: World&, x: i32, y: i32, z: i32) -> u16 {
    return get_block_dim(w, DIM_OVERWORLD, x, y, z);
}

// Non-loading block read: returns (state, loaded). Used by randomticks/mobspawn so they never trigger chunkgen.
fn get_block_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u16, bool {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return blocks::AIR, false; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 || idx >= w.chunks.len { return blocks::AIR, false; }
    return chunk::get_block(w.chunks[idx], x - cx * 16, y, z - cz * 16), true;
}

// Non-loading block read returning AIR when the target chunk is not yet loaded.
// Matches vanilla Level.getBlockStateIfLoaded() so player/mob movement never stalls 20 Hz on sync worldgen.
fn get_block_or_air(w: World&, x: i32, y: i32, z: i32) -> u16 {
    let b, _ = get_block_if_loaded(w, x, y, z);
    return b;
}

fn get_sky_light_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::MIN_Y { return 0; }
    if y > chunk::MAX_Y { return 15; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 || idx >= w.chunks.len { return 15; }
    return chunk::get_sky_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

fn get_block_light_if_loaded(w: World&, x: i32, y: i32, z: i32) -> u8 {
    if y < chunk::MIN_Y || y > chunk::MAX_Y { return 0; }
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = find_chunk(w, cx, cz);
    if idx < 0 || idx >= w.chunks.len { return 0; }
    return chunk::get_block_light_idx(w.chunks[idx], chunk::block_index(x - cx * 16, y, z - cz * 16));
}

var g_lava_react_ids_inited: bool = false;
var g_soul_soil_id:          u16  = 0;
var g_blue_ice_id:           u16  = 0;
var g_basalt_id:             u16  = 0;

fn ensure_lava_react_ids() {
    if g_lava_react_ids_inited { return; }
    g_soul_soil_id = blocks::id_by_name("minecraft:soul_soil");
    g_blue_ice_id = blocks::id_by_name("minecraft:blue_ice");
    g_basalt_id = blocks::id_by_name("minecraft:basalt");
    if g_soul_soil_id != blocks::AIR || g_blue_ice_id != blocks::AIR || g_basalt_id != blocks::AIR {
        g_lava_react_ids_inited = true;
    }
}

// Vanilla LiquidBlock.shouldSpreadLiquid: immediate lava reaction on placement or neighbor change.
// Checks the 5 non-DOWN neighbors (UP, +X, -X, +Z, -Z):
// - Adjacent/above water (or waterlogged block): lava source -> OBSIDIAN, flowing lava -> COBBLESTONE.
// - Below is soul_soil + adjacent/above blue_ice: lava -> BASALT.
fn try_react_lava_at(w: World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let cur, ok = get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok || !is_lava_state(cur) { return false; }

    let dx5: i32[5] = [0, 1, -1, 0, 0];
    let dy5: i32[5] = [1, 0, 0, 0, 0];
    let dz5: i32[5] = [0, 0, 0, 1, -1];
    for d in 5 {
        let nb, nok = get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
        if nok && is_water_state(nb) {
            let result = if cur == blocks::LAVA { blocks::OBSIDIAN } else { blocks::COBBLESTONE };
            let _ = set_block_dim_raw(w, dim, x, y, z, result);
            return true;
        }
    }

    if y > chunk::dim_min_y(dim) {
        let below, bok = get_block_if_loaded_dim(w, dim, x, y - 1, z);
        if bok && below != blocks::AIR {
            ensure_lava_react_ids();
            if g_soul_soil_id != blocks::AIR
                && below == g_soul_soil_id
                && g_blue_ice_id != blocks::AIR
                && g_basalt_id != blocks::AIR {
                for d in 5 {
                    let nb, nok = get_block_if_loaded_dim(w, dim, x + dx5[d], y + dy5[d], z + dz5[d]);
                    if nok && nb == g_blue_ice_id {
                        let _ = set_block_dim_raw(w, dim, x, y, z, g_basalt_id);
                        return true;
                    }
                }
            }
        }
    }
    return false;
}

fn update_bubble_column_at(w: World&, dim: i32, x: i32, y: i32, z: i32) {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);
    // Walk down through water/bubble column blocks to find the supporting block.
    var base_y = y;
    while base_y > min_y {
        let cur, ok_c = get_block_if_loaded_dim(w, dim, x, base_y, z);
        if !ok_c { return; }
        if cur == blocks::WATER || blocks::is_bubble_column(cur) {
            base_y--;
        } else {
            break;
        }
    }
    let base, ok_b = get_block_if_loaded_dim(w, dim, x, base_y, z);
    if !ok_b { return; }

    let desired: u16 = if base == blocks::SOUL_SAND {
        blocks::BUBBLE_COLUMN_UP
    } else if base == blocks::MAGMA_BLOCK {
        blocks::BUBBLE_COLUMN_DRAG
    } else {
        blocks::WATER
    };

    var cy = if desired == blocks::WATER && blocks::is_bubble_column(base) { base_y } else { base_y + 1 };
    while cy <= max_y {
        let blk, ok_u = get_block_if_loaded_dim(w, dim, x, cy, z);
        if !ok_u { break; }
        if desired != blocks::WATER {
            if blk == blocks::WATER || blocks::is_bubble_column(blk) {
                if blk != desired {
                    let _ = set_block_dim_raw(w, dim, x, cy, z, desired);
                }
                cy++;
            } else {
                break;
            }
        } else {
            if blocks::is_bubble_column(blk) {
                let _ = set_block_dim_raw(w, dim, x, cy, z, blocks::WATER);
                cy++;
            } else {
                break;
            }
        }
    }
}

var g_wb_name_buf:        u8[>..] = [];
var g_wb_state_buf:       u8[>..] = [];
var g_wb_conn_name_buf:   u8[>..] = [];
var g_wb_conn_target_buf: u8[>..] = [];

fn is_snowy_top_state(id: u16) -> bool {
    if blocks::is_air_like(id) { return false; }
    if (id >= blocks::SNOW && id <= blocks::SNOW + 7) || id == blocks::SNOW_BLOCK { return true; }
    g_wb_name_buf.clear();
    blocks::append_name(id, g_wb_name_buf);
    return g_wb_name_buf == "minecraft:powder_snow";
}

// Vanilla SnowyDirtBlock.updateShape: sync snowy=true/false on grass_block, mycelium,
// and podzol directly below (x, y, z) whenever the block above changes.
fn sync_snowy_dirt_below_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, above: u16) {
    if y <= chunk::dim_min_y(dim) { return; }
    let below, ok = get_block_if_loaded_dim(w, dim, x, y - 1, z);
    if !ok { return; }
    let is_grass = below == blocks::GRASS_BLOCK || below == blocks::GRASS_BLOCK - 1;
    let is_mycel = below == blocks::MYCELIUM || below == blocks::MYCELIUM - 1;
    var is_podzol = false;
    if !is_grass && !is_mycel {
        if blocks::is_air_like(below) || below == blocks::STONE || below == blocks::DIRT || below == blocks::BEDROCK {
            return;
        }
        g_wb_name_buf.clear();
        blocks::append_name(below, g_wb_name_buf);
        if g_wb_name_buf == "minecraft:podzol" {
            is_podzol = true;
        } else {
            return;
        }
    }
    let want_snowy = is_snowy_top_state(above);
    var target: u16 = below;
    if is_grass {
        target = if want_snowy { blocks::GRASS_BLOCK - 1 } else { blocks::GRASS_BLOCK };
    } else if is_mycel {
        target = if want_snowy { blocks::MYCELIUM - 1 } else { blocks::MYCELIUM };
    } else if is_podzol {
        let tid = blocks::id_by_state_str(
            if want_snowy { "minecraft:podzol[snowy=true]" } else { "minecraft:podzol[snowy=false]" },
        );
        if tid >= 0 {
            target = tid as u16;
        }
    }
    if target != below {
        let _ = set_block_dim_raw(w, dim, x, y - 1, z, target);
        let _ = trigger_adjacent_observers_dim(w, dim, x, y - 1, z);
    }
}

// ============================================================================
// Vanilla Neighbor Connection updateShape (Panes/Bars, Fences, Walls, Scaffolding)
// ============================================================================
// Kind codes: 0=none, 1=pane/bars, 2=wood_fence, 3=nether_brick_fence, 4=wall, 5=scaffolding.
fn connectable_block_kind(id: u16) -> u8 {
    if blocks::is_air_like(id) || blocks::is_fluid(id) || blocks::is_leaves(id) { return 0; }
    if id == blocks::STONE || id == blocks::DIRT || id == blocks::GRASS_BLOCK || id == blocks::GRASS_BLOCK - 1
        || id == blocks::BEDROCK || id == blocks::COBBLESTONE || id == blocks::OAK_PLANKS
        || id == blocks::SAND || id == blocks::GRAVEL || id == blocks::DEEPSLATE
        || id == blocks::NETHERRACK || id == blocks::END_STONE {
        return 0;
    }
    g_wb_name_buf.clear();
    blocks::append_name(id, g_wb_name_buf);
    if sup_str_ends_with(g_wb_name_buf, "_pane") || sup_str_ends_with(g_wb_name_buf, "_bars") { return 1; }
    if sup_str_ends_with(g_wb_name_buf, "_fence") {
        return if g_wb_name_buf == "minecraft:nether_brick_fence" { 3 } else { 2 };
    }
    if sup_str_ends_with(g_wb_name_buf, "_wall") { return 4; }
    if g_wb_name_buf == "minecraft:scaffolding" { return 5; }
    return 0;
}

fn is_connection_exception_name(name: const u8[:]) -> bool {
    return name == "minecraft:barrier"
        || name == "minecraft:carved_pumpkin"
        || name == "minecraft:jack_o_lantern"
        || name == "minecraft:melon"
        || name == "minecraft:pumpkin"
        || sup_str_ends_with(name, "shulker_box");
}

fn is_sturdy_connect_face_dir(id: u16, face_dir: u8) -> bool {
    if blocks::is_air_like(id) || blocks::is_fluid(id) || blocks::is_leaves(id) { return false; }
    if id == blocks::STONE || id == blocks::DIRT || id == blocks::GRASS_BLOCK || id == blocks::GRASS_BLOCK - 1
        || id == blocks::COBBLESTONE || id == blocks::OAK_PLANKS || id == blocks::BEDROCK
        || id == blocks::SAND || id == blocks::RED_SAND || id == blocks::GRAVEL
        || id == blocks::OAK_LOG || id == blocks::OBSIDIAN || id == blocks::NETHERRACK
        || id == blocks::DEEPSLATE || id == blocks::SNOW_BLOCK || id == blocks::GLOWSTONE
        || id == blocks::END_STONE || id == blocks::MYCELIUM || id == blocks::MYCELIUM - 1 {
        return true;
    }
    g_wb_name_buf.clear();
    blocks::append_name(id, g_wb_name_buf);
    if is_connection_exception_name(g_wb_name_buf) { return false; }
    if sup_str_ends_with(g_wb_name_buf, "_stairs") {
        return is_stair_sturdy_side_face(id, face_dir);
    }
    if is_full_solid_block(id) { return true; }
    return g_wb_name_buf == "minecraft:glass"
        || g_wb_name_buf == "minecraft:tinted_glass"
        || sup_str_ends_with(g_wb_name_buf, "_stained_glass")
        || g_wb_name_buf == "minecraft:ice"
        || g_wb_name_buf == "minecraft:packed_ice"
        || g_wb_name_buf == "minecraft:blue_ice"
        || g_wb_name_buf == "minecraft:slime_block";
}

fn is_sturdy_connect_face(id: u16) -> bool {
    return is_sturdy_connect_face_dir(id, NEIGHBOR_DIR_DOWN);
}

fn fence_gate_connects_axis(nb: u16, along_x: bool) -> bool {
    if blocks::is_air_like(nb) || blocks::is_fluid(nb) { return false; }
    g_wb_name_buf.clear();
    blocks::append_name(nb, g_wb_name_buf);
    if !sup_str_ends_with(g_wb_name_buf, "_fence_gate") { return false; }
    g_wb_state_buf.clear();
    blocks::append_canonical_state(nb, g_wb_state_buf);
    if along_x {
        return sup_str_has_sub(g_wb_state_buf, "facing=north") || sup_str_has_sub(g_wb_state_buf, "facing=south");
    }
    return sup_str_has_sub(g_wb_state_buf, "facing=east") || sup_str_has_sub(g_wb_state_buf, "facing=west");
}

fn pane_connects_to(nb: u16, face_dir: u8) -> bool {
    if blocks::is_air_like(nb) || blocks::is_fluid(nb) || blocks::is_leaves(nb) { return false; }
    let k = connectable_block_kind(nb);
    if k == 1 || k == 4 { return true; }
    return is_sturdy_connect_face_dir(nb, face_dir);
}

fn fence_connects_to(my_kind: u8, nb: u16, face_dir: u8) -> bool {
    if blocks::is_air_like(nb) || blocks::is_fluid(nb) || blocks::is_leaves(nb) { return false; }
    let k = connectable_block_kind(nb);
    if k == my_kind { return true; }
    let along_x = face_dir == NEIGHBOR_DIR_WEST || face_dir == NEIGHBOR_DIR_EAST;
    if fence_gate_connects_axis(nb, along_x) { return true; }
    return is_sturdy_connect_face_dir(nb, face_dir);
}

fn wall_connects_to(nb: u16, face_dir: u8) -> bool {
    if blocks::is_air_like(nb) || blocks::is_fluid(nb) || blocks::is_leaves(nb) { return false; }
    let k = connectable_block_kind(nb);
    if k == 4 || k == 1 { return true; }
    let along_x = face_dir == NEIGHBOR_DIR_WEST || face_dir == NEIGHBOR_DIR_EAST;
    if fence_gate_connects_axis(nb, along_x) { return true; }
    return is_sturdy_connect_face_dir(nb, face_dir);
}

fn wall_side_shape(connected: bool, above: u16, dir_none: const u8[:], dir_false: const u8[:]) -> const u8[:] {
    if !connected { return "none"; }
    if !blocks::is_air_like(above) && !blocks::is_fluid(above) {
        if is_sturdy_connect_face(above) { return "tall"; }
        let ak = connectable_block_kind(above);
        if ak == 4 || ak == 1 {
            g_wb_state_buf.clear();
            blocks::append_canonical_state(above, g_wb_state_buf);
            if ak == 4 && !sup_str_has_sub(g_wb_state_buf, dir_none) { return "tall"; }
            if ak == 1 && !sup_str_has_sub(g_wb_state_buf, dir_false) { return "tall"; }
        }
    }
    return "low";
}

fn scaffolding_distance_of(id: u16) -> i32 {
    if connectable_block_kind(id) != 5 { return -1; }
    g_wb_state_buf.clear();
    blocks::append_canonical_state(id, g_wb_state_buf);
    if sup_str_has_sub(g_wb_state_buf, "distance=0") { return 0; }
    if sup_str_has_sub(g_wb_state_buf, "distance=1") { return 1; }
    if sup_str_has_sub(g_wb_state_buf, "distance=2") { return 2; }
    if sup_str_has_sub(g_wb_state_buf, "distance=3") { return 3; }
    if sup_str_has_sub(g_wb_state_buf, "distance=4") { return 4; }
    if sup_str_has_sub(g_wb_state_buf, "distance=5") { return 5; }
    if sup_str_has_sub(g_wb_state_buf, "distance=6") { return 6; }
    return 7;
}

fn update_connectable_at_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) {
    let cur, ok = get_block_if_loaded_dim(w, dim, x, y, z);
    if !ok { return; }
    let kind = connectable_block_kind(cur);
    if kind == 0 { return; }

    g_wb_conn_name_buf.clear();
    blocks::append_name(cur, g_wb_conn_name_buf);
    g_wb_state_buf.clear();
    blocks::append_canonical_state(cur, g_wb_state_buf);
    let wl = if sup_str_has_sub(g_wb_state_buf, "waterlogged=true") { "true" } else { "false" };

    let nb_e, ok_e = get_block_if_loaded_dim(w, dim, x + 1, y, z);
    let nb_w, ok_w = get_block_if_loaded_dim(w, dim, x - 1, y, z);
    let nb_n, ok_n = get_block_if_loaded_dim(w, dim, x, y, z - 1);
    let nb_s, ok_s = get_block_if_loaded_dim(w, dim, x, y, z + 1);
    let e_id: u16 = if ok_e { nb_e } else { blocks::AIR };
    let w_id: u16 = if ok_w { nb_w } else { blocks::AIR };
    let n_id: u16 = if ok_n { nb_n } else { blocks::AIR };
    let s_id: u16 = if ok_s { nb_s } else { blocks::AIR };

    g_wb_conn_target_buf.clear();
    if kind == 1 || kind == 2 || kind == 3 {
        let ce = if kind == 1 { pane_connects_to(e_id, NEIGHBOR_DIR_WEST) } else { fence_connects_to(kind, e_id, NEIGHBOR_DIR_WEST) };
        let cw = if kind == 1 { pane_connects_to(w_id, NEIGHBOR_DIR_EAST) } else { fence_connects_to(kind, w_id, NEIGHBOR_DIR_EAST) };
        let cn = if kind == 1 { pane_connects_to(n_id, NEIGHBOR_DIR_SOUTH) } else { fence_connects_to(kind, n_id, NEIGHBOR_DIR_SOUTH) };
        let cs = if kind == 1 { pane_connects_to(s_id, NEIGHBOR_DIR_NORTH) } else { fence_connects_to(kind, s_id, NEIGHBOR_DIR_NORTH) };
        format(
            g_wb_conn_target_buf,
            g_wb_conn_name_buf,
            "[east=", if ce { "true" } else { "false" },
            ",north=", if cn { "true" } else { "false" },
            ",south=", if cs { "true" } else { "false" },
            ",waterlogged=", wl,
            ",west=", if cw { "true" } else { "false" },
            "]",
        );
    } else if kind == 4 {
        let nb_u, ok_u = get_block_if_loaded_dim(w, dim, x, y + 1, z);
        let u_id: u16 = if ok_u { nb_u } else { blocks::AIR };
        let ce = wall_connects_to(e_id, NEIGHBOR_DIR_WEST);
        let cw = wall_connects_to(w_id, NEIGHBOR_DIR_EAST);
        let cn = wall_connects_to(n_id, NEIGHBOR_DIR_SOUTH);
        let cs = wall_connects_to(s_id, NEIGHBOR_DIR_NORTH);
        let se = wall_side_shape(ce, u_id, "east=none", "east=false");
        let sw = wall_side_shape(cw, u_id, "west=none", "west=false");
        let sn = wall_side_shape(cn, u_id, "north=none", "north=false");
        let ss = wall_side_shape(cs, u_id, "south=none", "south=false");
        let straight = (cn && cs && !ce && !cw) || (ce && cw && !cn && !cs);
        var raise_up = !straight;
        if straight && !blocks::is_air_like(u_id) && !blocks::is_fluid(u_id) {
            if connectable_block_kind(u_id) == 4 {
                g_wb_state_buf.clear();
                blocks::append_canonical_state(u_id, g_wb_state_buf);
                raise_up = sup_str_has_sub(g_wb_state_buf, "up=true");
            } else if !is_sturdy_connect_face(u_id) {
                raise_up = true;
            }
        }
        format(
            g_wb_conn_target_buf,
            g_wb_conn_name_buf,
            "[east=", se,
            ",north=", sn,
            ",south=", ss,
            ",up=", if raise_up { "true" } else { "false" },
            ",waterlogged=", wl,
            ",west=", sw,
            "]",
        );
    } else if kind == 5 {
        let nb_d, ok_d = get_block_if_loaded_dim(w, dim, x, y - 1, z);
        let d_id: u16 = if ok_d { nb_d } else { blocks::AIR };
        let d_scaff = scaffolding_distance_of(d_id);
        let d_solid = is_full_solid_block(d_id);
        var dist: i32 = 7;
        if d_scaff >= 0 {
            dist = d_scaff;
        } else if d_solid {
            dist = 0;
        } else {
            let h_ids: u16[4] = [e_id, w_id, n_id, s_id];
            for hi in 4 {
                let hd = scaffolding_distance_of(h_ids[hi]);
                if hd >= 0 && hd + 1 < dist {
                    dist = hd + 1;
                }
            }
        }
        let is_bottom = dist > 0 && d_scaff < 0 && !d_solid;
        format(
            g_wb_conn_target_buf,
            g_wb_conn_name_buf,
            "[bottom=", if is_bottom { "true" } else { "false" },
            ",distance=", dist,
            ",waterlogged=", wl,
            "]",
        );
    }

    if g_wb_conn_target_buf.len > 0 {
        let tid = blocks::id_by_state_str(g_wb_conn_target_buf);
        if tid >= 0 && (tid as u16) != cur {
            let _ = set_block_dim_raw(w, dim, x, y, z, tid as u16);
            let _ = trigger_adjacent_observers_dim(w, dim, x, y, z);
        }
    }
}

fn sync_connectable_neighbors_dim(w: World&, dim: i32, x: i32, y: i32, z: i32) {
    update_connectable_at_dim(w, dim, x, y, z);
    let order = neighbor_update_order();
    for d in 6 {
        let off = order[d];
        update_connectable_at_dim(w, dim, x + off.dx, y + off.dy, z + off.dz);
    }
}

fn set_block_dim(w: World&, dim: i32, x: i32, y: i32, z: i32, state: u16) {
    let old_state, _ = get_block_if_loaded_dim(w, dim, x, y, z);
    if !set_block_dim_raw(w, dim, x, y, z, state) { return; }

    // Notify observers watching (x, y, z) in exact vanilla WEST, EAST, DOWN, UP, NORTH, SOUTH order.
    let _ = trigger_adjacent_observers_dim(w, dim, x, y, z);

    // Vanilla SnowyDirtBlock.updateShape on (x, y - 1, z) when block above changes.
    sync_snowy_dirt_below_dim(w, dim, x, y, z, state);

    // Vanilla neighbor connection updateShape for panes/bars, fences, walls, and scaffolding.
    sync_connectable_neighbors_dim(w, dim, x, y, z);

    // Update Soul Sand / Magma Block bubble columns above or at this cell.
    if state == blocks::SOUL_SAND || state == blocks::MAGMA_BLOCK || state == blocks::WATER || blocks::is_bubble_column(state) {
        update_bubble_column_at(w, dim, x, y, z);
    } else {
        if y < chunk::MAX_Y {
            let above, ok_a = get_block_if_loaded_dim(w, dim, x, y + 1, z);
            if ok_a && (above == blocks::WATER || blocks::is_bubble_column(above)) {
                update_bubble_column_at(w, dim, x, y + 1, z);
            }
        }
    }

    // Immediate Vanilla LiquidBlock.onPlace / neighborChanged lava reactions.
    if is_lava_state(state) {
        let _ = try_react_lava_at(w, dim, x, y, z);
    } else if is_water_state(state) {
        // Water placed at (x, y, z) is UP/+X/-X/+Z/-Z relative to lava at (DOWN, -X, +X, -Z, +Z).
        let rdx: i32[5] = [0, 1, -1, 0, 0];
        let rdy: i32[5] = [-1, 0, 0, 0, 0];
        let rdz: i32[5] = [0, 0, 0, 1, -1];
        for d in 5 {
            let _ = try_react_lava_at(w, dim, x + rdx[d], y + rdy[d], z + rdz[d]);
        }
    } else if state != blocks::AIR {
        // Only check basalt reactions when an adjacent loaded cell is actually lava.
        let order = neighbor_update_order();
        for d in 6 {
            let off = order[d];
            let nx = x + off.dx;
            let ny = y + off.dy;
            let nz = z + off.dz;
            let nb, ok_nb = get_block_if_loaded_dim(w, dim, nx, ny, nz);
            if ok_nb && is_lava_state(nb) {
                let _ = try_react_lava_at(w, dim, nx, ny, nz);
            }
        }
    }

    // Queue vanilla BlockBehaviour.canSurvive cascade for the next world tick so immediate
    // drop-collecting callers (play_world_break / cascade_support_break_collect) still run first.
    if !blocks::is_air_like(old_state) {
        let support_capable = blocks::is_solid(old_state)
            || is_sugar_cane_block(old_state)
            || is_cactus_block(old_state)
            || blocks::is_water(old_state);
        let same_block = blocks::default_state_id(old_state) == blocks::default_state_id(state);
        if support_capable && !same_block {
            queue_support_check_dim(dim, x, y, z, false);
        }
    } else if blocks::is_solid(state) || is_lava_state(state) || is_cactus_block(state) {
        queue_support_check_dim(dim, x, y, z, true);
    }
}

fn set_block(w: World&, x: i32, y: i32, z: i32, state: u16) {
    set_block_dim(w, DIM_OVERWORLD, x, y, z, state);
}

fn surface_y_dim(w: World&, dim: i32, x: i32, z: i32) -> i32 {
    let cx = floor_div16(x);
    let cz = floor_div16(z);
    let idx = ensure_chunk_dim(w, dim, cx, cz);
    return chunk::surface_y(w.chunks[idx], x - cx * 16, z - cz * 16);
}

fn surface_y(w: World&, x: i32, z: i32) -> i32 {
    return surface_y_dim(w, DIM_OVERWORLD, x, z);
}

const SPAWN_MIN_GROUND_Y:          i32 = chunk::MIN_Y;
const SPAWN_MAX_GROUND_Y:          i32 = chunk::MAX_Y - 2;
const SPAWN_MIN_FEET_Y:            i32 = chunk::MIN_Y + 1;
const SPAWN_MAX_FEET_Y:            i32 = chunk::MAX_Y - 1;
const SPAWN_MAX_COLUMN_SCAN:       i32 = SPAWN_MAX_GROUND_Y - SPAWN_MIN_GROUND_Y + 1;
const SPAWN_SPIRAL_RADIUS:         i32 = 256;
const SPAWN_SPIRAL_STEP:           i32 = 8;
const SPAWN_SPIRAL_MAX_NEW_CHUNKS: i64 = 24;
const SPAWN_EYE_HEIGHT:            f64 = 1.62;

fn clamp_spawn_feet_y(y: f64) -> f64 {
    if y != y {
        return terrain::SEA_LEVEL + 1;
    }
    let lo: f64 = SPAWN_MIN_FEET_Y;
    let hi: f64 = SPAWN_MAX_FEET_Y;
    if y < lo { return lo; }
    if y > hi { return hi; }
    return y;
}

// Canonical feet-Y <-> Bedrock wire eye-Y conversions (Java uses canonical feet Y directly;
// Bedrock StartGame/MovePlayer/Respawn/PlayerAuthInput use eye Y = feet Y + 1.62).
fn spawn_feet_to_eye_y(feet_y: f64) -> f64 {
    return clamp_spawn_feet_y(feet_y) + SPAWN_EYE_HEIGHT;
}

fn spawn_eye_to_feet_y(eye_y: f64) -> f64 {
    return clamp_spawn_feet_y(eye_y - SPAWN_EYE_HEIGHT);
}

fn is_hazardous_spawn_block(state: u16) -> bool {
    if blocks::is_air_like(state) { return false; }
    if blocks::is_fluid(state) || blocks::is_lava(state) || blocks::is_water(state) || blocks::is_bubble_column(state) {
        return true;
    }
    if state == blocks::MAGMA_BLOCK || is_cactus_block(state) { return true; }
    // Fast-path common safe terrain/foliage blocks without registry name lookup.
    if state == blocks::STONE
        || state == blocks::GRANITE
        || state == blocks::DIORITE
        || state == blocks::ANDESITE
        || state == blocks::GRASS_BLOCK
        || state == blocks::DIRT
        || state == blocks::COBBLESTONE
        || state == blocks::BEDROCK
        || state == blocks::SAND
        || state == blocks::RED_SAND
        || state == blocks::GRAVEL
        || state == blocks::DEEPSLATE
        || state == blocks::OAK_PLANKS
        || state == blocks::OAK_LOG
        || state == blocks::SHORT_GRASS
        || state == blocks::TORCH
        || state == blocks::SNOW_BLOCK
        || state == blocks::NETHERRACK
        || state == blocks::END_STONE {
        return false;
    }
    g_wb_name_buf.clear();
    blocks::append_name(state, g_wb_name_buf);
    return g_wb_name_buf == "minecraft:fire"
        || g_wb_name_buf == "minecraft:soul_fire"
        || g_wb_name_buf == "minecraft:campfire"
        || g_wb_name_buf == "minecraft:soul_campfire"
        || g_wb_name_buf == "minecraft:sweet_berry_bush"
        || g_wb_name_buf == "minecraft:wither_rose"
        || g_wb_name_buf == "minecraft:powder_snow"
        || g_wb_name_buf == "minecraft:pointed_dripstone"
        || g_wb_name_buf == "minecraft:cobweb";
}

fn is_valid_spawn_surface(top: u16) -> bool {
    if blocks::is_air_like(top) || is_hazardous_spawn_block(top) { return false; }
    if top == blocks::ICE { return false; }
    return blocks::is_solid(top);
}

// Clearance check for the 2-block player body volume (feet = ground + 1, head = ground + 2).
fn is_safe_spawn_clearance(state: u16) -> bool {
    if blocks::is_air_like(state) { return true; }
    if blocks::is_solid(state) || is_hazardous_spawn_block(state) { return false; }
    return true;
}

fn spawn_ground_bounds_dim(dim: i32) -> i32, i32 {
    if dim == DIM_NETHER { return 0, 124; } // keep feet <= 125 & head <= 126 below the Y=127 bedrock roof
    if dim == DIM_END { return 0, 253; }
    return SPAWN_MIN_GROUND_Y, SPAWN_MAX_GROUND_Y;
}

fn is_safe_spawn_standing_spot_dim(w: World&, dim: i32, x: i32, ground_y: i32, z: i32) -> bool {
    let min_gy, max_gy = spawn_ground_bounds_dim(dim);
    if ground_y < min_gy || ground_y > max_gy { return false; }
    if !is_valid_spawn_surface(get_block_dim(w, dim, x, ground_y, z)) { return false; }
    if !is_safe_spawn_clearance(get_block_dim(w, dim, x, ground_y + 1, z)) { return false; }
    return is_safe_spawn_clearance(get_block_dim(w, dim, x, ground_y + 2, z));
}

// Deterministically resolves the highest safe canonical feet Y in column (x, z) within per-dimension bounds
// (Overworld ground [-64..317], Nether [0..124] strictly under the Y=127 bedrock roof, End [0..253]).
// Fast-paths O(1) on open-sky terrain and bounds downward cavern scans to SPAWN_MAX_COLUMN_SCAN steps.
fn resolve_safe_spawn_y_dim(w: World&, dim: i32, x: i32, z: i32) -> f64, bool {
    let min_gy, max_gy = spawn_ground_bounds_dim(dim);
    let raw_top = surface_y_dim(w, dim, x, z);
    if raw_top < min_gy {
        return 0.0, false;
    }
    var start_y = raw_top;
    if start_y > max_gy {
        start_y = max_gy;
    }
    if is_safe_spawn_standing_spot_dim(w, dim, x, start_y, z) {
        return start_y + 1, true;
    }
    var head = get_block_dim(w, dim, x, start_y + 2, z);
    var feet = get_block_dim(w, dim, x, start_y + 1, z);
    var y = start_y;
    var steps: i32 = 0;
    while y >= min_gy && steps < SPAWN_MAX_COLUMN_SCAN {
        let ground = get_block_dim(w, dim, x, y, z);
        if is_valid_spawn_surface(ground)
            && is_safe_spawn_clearance(feet)
            && is_safe_spawn_clearance(head) {
            return y + 1, true;
        }
        head = feet;
        feet = ground;
        y--;
        steps++;
    }
    return 0.0, false;
}

fn resolve_safe_spawn_y(w: World&, x: i32, z: i32) -> f64, bool {
    return resolve_safe_spawn_y_dim(w, DIM_OVERWORLD, x, z);
}

// Refresh the landing height at an already selected world spawn column.
fn safe_respawn_y(w: World&, x: i32, z: i32, fallback: f64) -> f64 {
    let ry, ok = resolve_safe_spawn_y(w, x, z);
    if ok {
        return ry;
    }
    return clamp_spawn_feet_y(fallback);
}

// Compute safe dry spawn once and cache it. Accepts any valid non-water/non-lava/non-ice solid
// surface > SEA_LEVEL with 2 clear passable blocks strictly within [-64..319], falling back to
// the first safe lower-elevation pocket if no dry surface > SEA_LEVEL exists in the spiral.
fn find_safe_spawn(w: World&) -> i32, f64, i32 {
    if w.spawn_computed {
        return w.spawn_x, w.spawn_y, w.spawn_z;
    }
    if w.is_superflat {
        w.spawn_x = 0;
        w.spawn_y = clamp_spawn_feet_y(terrain::SUPERFLAT_SPAWN_Y);
        w.spawn_z = 0;
        w.spawn_computed = true;
        return w.spawn_x, w.spawn_y, w.spawn_z;
    }
    let chunks_before = w.chunks.len;
    var has_low_fallback = false;
    var low_x: i32 = 0;
    var low_y: f64 = terrain::SEA_LEVEL + 1;
    var low_z: i32 = 0;
    var r:     i32 = 0;
    while r <= SPAWN_SPIRAL_RADIUS {
        let step = if r >= 48 { SPAWN_SPIRAL_STEP * 2 } else { SPAWN_SPIRAL_STEP };
        var dz = -r;
        while dz <= r {
            var dx = -r;
            while dx <= r {
                if abs_i32(dx) == r || abs_i32(dz) == r {
                    if r > 32 && (w.chunks.len - chunks_before) >= SPAWN_SPIRAL_MAX_NEW_CHUNKS {
                        break;
                    }
                    let ry, ok = resolve_safe_spawn_y(w, dx, dz);
                    if ok {
                        if ry > terrain::SEA_LEVEL {
                            w.spawn_x = dx;
                            w.spawn_y = ry;
                            w.spawn_z = dz;
                            w.spawn_computed = true;
                            return w.spawn_x, w.spawn_y, w.spawn_z;
                        }
                        if !has_low_fallback {
                            has_low_fallback = true;
                            low_x = dx;
                            low_y = ry;
                            low_z = dz;
                        }
                    }
                }
                dx += step;
            }
            if r > 32 && (w.chunks.len - chunks_before) >= SPAWN_SPIRAL_MAX_NEW_CHUNKS {
                break;
            }
            dz += step;
        }
        if r > 32 && (w.chunks.len - chunks_before) >= SPAWN_SPIRAL_MAX_NEW_CHUNKS {
            break;
        }
        r += step;
    }
    if has_low_fallback {
        w.spawn_x = low_x;
        w.spawn_y = low_y;
        w.spawn_z = low_z;
        w.spawn_computed = true;
        return w.spawn_x, w.spawn_y, w.spawn_z;
    }
    let sy0 = surface_y(w, 0, 0);
    w.spawn_x = 0;
    w.spawn_y = if sy0 >= SPAWN_MIN_GROUND_Y && sy0 <= SPAWN_MAX_GROUND_Y {
        sy0 + 1
    } else {
        clamp_spawn_feet_y(terrain::SEA_LEVEL + 1)
    };
    w.spawn_z = 0;
    w.spawn_computed = true;
    return w.spawn_x, w.spawn_y, w.spawn_z;
}
