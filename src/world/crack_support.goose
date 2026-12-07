// Block mining crack-stage manager (0..9), vanilla Java 26.3 break speed / tool tiers / harvest gating,
// and BFS block support cascade rules.
//
// Public invariants:
// - Support bitmasks are lazily memoized per canonical `u16` block state ID in `g_crack_flag_cache` (`CF_CACHED`).
// - `same_block_name` treats distinct air-like states as non-matching unless their state IDs are equal.
namespace crack;

import std;
import gameplay.blocks;
import world.chunk;
import world.world;

// Exact vanilla Java 26.3 base tool tier mining speeds.
import world.crack_mining;

fn has_substring(hay: const u8[:], needle: const u8[:]) -> bool {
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

var g_ck_name_a:    u8[>..] = [];
var g_ck_name_b:    u8[>..] = [];
var g_ck_flag_name: u8[>..] = [];
var g_ck_flag_st:   u8[>..] = [];
var g_ck_st_buf:    u8[>..] = [];
var g_ck_nb_st_buf: u8[>..] = [];

fn same_block_name(a: u16, b: u16) -> bool {
    if a == b { return true; }
    if blocks::is_air_like(a) || blocks::is_air_like(b) { return false; }
    g_ck_name_a.clear();
    g_ck_name_b.clear();
    blocks::append_name(a, g_ck_name_a);
    blocks::append_name(b, g_ck_name_b);
    return g_ck_name_a == g_ck_name_b;
}

fn facing_offset_from_state(st: const u8[:]) -> i32, i32, i32 {
    if has_substring(st, "facing=north") { return 0, 0, -1; }
    if has_substring(st, "facing=south") { return 0, 0, 1; }
    if has_substring(st, "facing=west") { return -1, 0, 0; }
    if has_substring(st, "facing=east") { return 1, 0, 0; }
    if has_substring(st, "facing=up") { return 0, 1, 0; }
    if has_substring(st, "facing=down") { return 0, -1, 0; }
    return 0, 0, 0;
}

fn ascending_rail_offset_from_state(st: const u8[:]) -> i32, i32 {
    if has_substring(st, "shape=ascending_east") { return 1, 0; }
    if has_substring(st, "shape=ascending_west") { return -1, 0; }
    if has_substring(st, "shape=ascending_north") { return 0, -1; }
    if has_substring(st, "shape=ascending_south") { return 0, 1; }
    return 0, 0;
}

const CF_SUPPORT_BELOW:     u16 = 0x0001;
const CF_REQ_SOLID:         u16 = 0x0002;
const CF_WALL_AWAY:         u16 = 0x0004;
const CF_VINE:              u16 = 0x0008;
const CF_REQ_ABOVE:         u16 = 0x0010;
const CF_DOOR:              u16 = 0x0020;
const CF_BED:               u16 = 0x0040;
const CF_FACE_MOUNTED:      u16 = 0x0080;
const CF_LANTERN:           u16 = 0x0100;
const CF_LILY_PAD:          u16 = 0x0200;
const CF_CACTUS:            u16 = 0x0400;
const CF_CARPET:            u16 = 0x0800;
const CF_RAIL:              u16 = 0x1000;
const CF_WALL_HANGING_SIGN: u16 = 0x2000;
const CF_CACHED:            u16 = 0x8000;

var g_crack_flag_cache: u16[>..] = [];

fn is_door_name(name: const u8[:]) -> bool {
    return ends_with(name, "_door") && !ends_with(name, "_trapdoor");
}

fn is_wall_attached_facing_away(name: const u8[:]) -> bool {
    return has_substring(name, "wall_torch") || has_substring(name, "wall_sign") ||
           has_substring(name, "wall_banner") || has_substring(name, "wall_fan") ||
           has_substring(name, "wall_head") || has_substring(name, "wall_skull") ||
           has_substring(name, "ladder") || has_substring(name, "tripwire_hook") ||
           name == "minecraft:shelf_mushroom";
}

fn crack_flags(id: u16) -> u16 {
    let idx = id as i64;
    if idx < g_crack_flag_cache.len && (g_crack_flag_cache[idx] & CF_CACHED) != 0 {
        return g_crack_flag_cache[idx];
    }
    while g_crack_flag_cache.len <= idx { g_crack_flag_cache.push(0); }
    var f: u16 = CF_CACHED;
    if blocks::is_air_like(id) {
        g_crack_flag_cache[idx] = f;
        return f;
    }
    g_ck_flag_name.clear();
    blocks::append_name(id, g_ck_flag_name);

    if !blocks::is_fluid(id) {
        if ends_with(g_ck_flag_name, "_slab") {
            g_ck_flag_st.clear();
            blocks::append_canonical_state(id, g_ck_flag_st);
            if has_substring(g_ck_flag_st, "type=top") || has_substring(g_ck_flag_st, "type=double") { f |= CF_SUPPORT_BELOW; }
        } else if ends_with(g_ck_flag_name, "_stairs") {
            g_ck_flag_st.clear();
            blocks::append_canonical_state(id, g_ck_flag_st);
            if has_substring(g_ck_flag_st, "half=top") { f |= CF_SUPPORT_BELOW; }
        } else if blocks::is_solid(id) || g_ck_flag_name == "minecraft:farmland" || g_ck_flag_name == "minecraft:dirt_path" ||
                  g_ck_flag_name == "minecraft:mud" || g_ck_flag_name == "minecraft:soul_sand" || g_ck_flag_name == "minecraft:scaffolding" ||
                  g_ck_flag_name == "minecraft:hopper" || ends_with(g_ck_flag_name, "_fence") || ends_with(g_ck_flag_name, "_wall") ||
                  ends_with(g_ck_flag_name, "_glass") {
            f |= CF_SUPPORT_BELOW;
        }
    }

    if is_door_name(g_ck_flag_name) { f |= CF_DOOR; }
    if ends_with(g_ck_flag_name, "_bed") { f |= CF_BED; }
    if g_ck_flag_name == "minecraft:lever" || ends_with(g_ck_flag_name, "_button") { f |= CF_FACE_MOUNTED; }
    if g_ck_flag_name == "minecraft:lantern" || g_ck_flag_name == "minecraft:soul_lantern" || ends_with(g_ck_flag_name, "copper_lantern") { f |= CF_LANTERN; }
    if is_wall_attached_facing_away(g_ck_flag_name) { f |= CF_WALL_AWAY; }
    if ends_with(g_ck_flag_name, "_wall_hanging_sign") { f |= CF_WALL_HANGING_SIGN; }
    if g_ck_flag_name == "minecraft:vine" { f |= CF_VINE; }
    if g_ck_flag_name == "minecraft:lily_pad" { f |= CF_LILY_PAD; }
    if g_ck_flag_name == "minecraft:cactus" { f |= CF_CACTUS; }
    if ends_with(g_ck_flag_name, "_carpet") { f |= CF_CARPET; }
    if g_ck_flag_name == "minecraft:rail" || ends_with(g_ck_flag_name, "_rail") { f |= CF_RAIL; }

    if g_ck_flag_name == "minecraft:torch" || g_ck_flag_name == "minecraft:redstone_torch" ||
       g_ck_flag_name == "minecraft:soul_torch" || g_ck_flag_name == "minecraft:copper_torch" ||
       g_ck_flag_name == "minecraft:redstone_wire" || g_ck_flag_name == "minecraft:short_grass" ||
       g_ck_flag_name == "minecraft:wheat" || g_ck_flag_name == "minecraft:sugar_cane" ||
       g_ck_flag_name == "minecraft:snow" || g_ck_flag_name == "minecraft:seagrass" ||
       has_substring(g_ck_flag_name, "pressure_plate") ||
       has_substring(g_ck_flag_name, "_sapling") ||
       has_substring(g_ck_flag_name, "_propagule") || has_substring(g_ck_flag_name, "repeater") ||
       has_substring(g_ck_flag_name, "comparator") ||
       g_ck_flag_name == "minecraft:cornflower" || g_ck_flag_name == "minecraft:torchflower" ||
       g_ck_flag_name == "minecraft:torchflower_crop" || g_ck_flag_name == "minecraft:wildflowers" ||
       g_ck_flag_name == "minecraft:sunflower" || g_ck_flag_name == "minecraft:flowering_azalea" ||
       has_substring(g_ck_flag_name, "poppy") || has_substring(g_ck_flag_name, "dandelion") ||
       has_substring(g_ck_flag_name, "tulip") || has_substring(g_ck_flag_name, "orchid") ||
       has_substring(g_ck_flag_name, "allium") || has_substring(g_ck_flag_name, "azure_bluet") ||
       has_substring(g_ck_flag_name, "oxeye_daisy") || has_substring(g_ck_flag_name, "lily_of_the_valley") ||
       has_substring(g_ck_flag_name, "wither_rose") || has_substring(g_ck_flag_name, "fern") ||
       g_ck_flag_name == "minecraft:brown_mushroom" || g_ck_flag_name == "minecraft:red_mushroom" ||
       has_substring(g_ck_flag_name, "red_shrub") || g_ck_flag_name == "minecraft:bamboo" ||
       g_ck_flag_name == "minecraft:kelp" || g_ck_flag_name == "minecraft:kelp_plant" ||
       has_substring(g_ck_flag_name, "twisting_vines") ||
       has_substring(g_ck_flag_name, "dead_bush") || has_substring(g_ck_flag_name, "sweet_berry_bush") ||
       has_substring(g_ck_flag_name, "pink_petals") || has_substring(g_ck_flag_name, "leaf_litter") ||
       has_substring(g_ck_flag_name, "carrots") || has_substring(g_ck_flag_name, "potatoes") ||
       has_substring(g_ck_flag_name, "beetroots") || has_substring(g_ck_flag_name, "nether_wart") ||
       has_substring(g_ck_flag_name, "candle") || has_substring(g_ck_flag_name, "cake") ||
       has_substring(g_ck_flag_name, "sea_pickle") ||
       has_substring(g_ck_flag_name, "potted_") ||
       (has_substring(g_ck_flag_name, "_sign") && !has_substring(g_ck_flag_name, "_wall_sign") && !has_substring(g_ck_flag_name, "_hanging_sign")) ||
       (has_substring(g_ck_flag_name, "_banner") && !has_substring(g_ck_flag_name, "_wall_banner")) {
        f |= CF_REQ_SOLID;
    }

    if has_substring(g_ck_flag_name, "weeping_vines") || has_substring(g_ck_flag_name, "cave_vines") ||
       has_substring(g_ck_flag_name, "pale_hanging_moss") || has_substring(g_ck_flag_name, "hanging_roots") ||
       has_substring(g_ck_flag_name, "spore_blossom") ||
       (ends_with(g_ck_flag_name, "_hanging_sign") && !ends_with(g_ck_flag_name, "_wall_hanging_sign")) {
        f |= CF_REQ_ABOVE;
    }

    g_crack_flag_cache[idx] = f;
    return f;
}

fn is_support_below(id: u16) -> bool { return (crack_flags(id) & CF_SUPPORT_BELOW) != 0; }
fn requires_solid_below(id: u16) -> bool { return (crack_flags(id) & CF_REQ_SOLID) != 0; }
fn is_wall_attached(id: u16) -> bool { return (crack_flags(id) & (CF_WALL_AWAY | CF_VINE | CF_WALL_HANGING_SIGN)) != 0; }
fn requires_support_above(id: u16) -> bool { return (crack_flags(id) & CF_REQ_ABOVE) != 0; }
fn is_cactus(id: u16) -> bool { return (crack_flags(id) & CF_CACTUS) != 0; }

struct SupportPos {
    x: i32,
    y: i32,
    z: i32,
}

struct PoppedBlock {
    x:         i32,
    y:         i32,
    z:         i32,
    old_state: u16,
    drop_loot: bool,
    dim:       i32 = 0,
}

fn has_any_solid_neighbor_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    return blocks::is_solid(world::get_block_dim(w, dim, x + 1, y, z)) ||
           blocks::is_solid(world::get_block_dim(w, dim, x - 1, y, z)) ||
           blocks::is_solid(world::get_block_dim(w, dim, x, y, z + 1)) ||
           blocks::is_solid(world::get_block_dim(w, dim, x, y, z - 1));
}

fn is_cactus_crowded_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> bool {
    let n1 = world::get_block_dim(w, dim, x + 1, y, z);
    let n2 = world::get_block_dim(w, dim, x - 1, y, z);
    let n3 = world::get_block_dim(w, dim, x, y, z + 1);
    let n4 = world::get_block_dim(w, dim, x, y, z - 1);
    return blocks::is_solid(n1) || blocks::is_lava(n1) || is_cactus(n1) ||
           blocks::is_solid(n2) || blocks::is_lava(n2) || is_cactus(n2) ||
           blocks::is_solid(n3) || blocks::is_lava(n3) || is_cactus(n3) ||
           blocks::is_solid(n4) || blocks::is_lava(n4) || is_cactus(n4);
}

var g_ck_bfs_queue:  SupportPos[>..]  = [];
var g_ck_popped_buf: PoppedBlock[>..] = [];

// 6-directional BFS support cascade from changed block (x, y, z) in `dim`.
// Appends exact coordinates and prior state of every broken block into `out`.
fn cascade_support_break_collect_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, out: PoppedBlock[>..]&) -> i32 {
    let min_y = chunk::dim_min_y(dim);
    let max_y = chunk::dim_max_y(dim);

    g_ck_bfs_queue.clear();
    g_ck_bfs_queue.push(SupportPos { x: x, y: y, z: z });

    let dx6: i32[6] = [0, 1, -1, 0, 0, 0];
    let dy6: i32[6] = [1, 0, 0, 0, 0, -1];
    let dz6: i32[6] = [0, 0, 0, 1, -1, 0];

    var popped: i32 = 0;
    var head:   i64 = 0;
    while head < g_ck_bfs_queue.len && popped < 128 {
        let cur = g_ck_bfs_queue[head];
        head++;
        for d in 6 {
            if popped >= 128 { break; }
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            if ny < min_y || ny > max_y { continue; }
            let nb = world::get_block_dim(w, dim, nx, ny, nz);
            if blocks::is_air_like(nb) { continue; }

            if blocks::has_gravity(nb) {
                if ny > min_y {
                    let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                    if blocks::is_air_like(below) || blocks::is_fluid(below) || blocks::is_replaceable(below) || !blocks::is_solid(below) {
                        world::schedule_tick(w, dim, nx, ny, nz, 2, world::TICK_KIND_GRAVITY, 0);
                    }
                }
                continue;
            }

            var unsupported = false;
            var drop_loot = true;
            let cf = crack_flags(nb);

            if (cf & CF_DOOR) != 0 || blocks::is_double_plant(nb) {
                g_ck_st_buf.clear();
                blocks::append_canonical_state(nb, g_ck_st_buf);
                if has_substring(g_ck_st_buf, "half=upper") {
                    let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                    g_ck_nb_st_buf.clear();
                    blocks::append_canonical_state(below, g_ck_nb_st_buf);
                    if !same_block_name(below, nb) || !has_substring(g_ck_nb_st_buf, "half=lower") {
                        unsupported = true;
                        drop_loot = false;
                    }
                } else {
                    let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                    if !is_support_below(below) {
                        unsupported = true;
                        drop_loot = true;
                    } else {
                        let above = world::get_block_dim(w, dim, nx, ny + 1, nz);
                        g_ck_nb_st_buf.clear();
                        blocks::append_canonical_state(above, g_ck_nb_st_buf);
                        if !same_block_name(above, nb) || !has_substring(g_ck_nb_st_buf, "half=upper") {
                            unsupported = true;
                            drop_loot = false;
                        }
                    }
                }
            } else if (cf & CF_BED) != 0 {
                g_ck_st_buf.clear();
                blocks::append_canonical_state(nb, g_ck_st_buf);
                let fdx, _, fdz = facing_offset_from_state(g_ck_st_buf);
                if fdx != 0 || fdz != 0 {
                    if has_substring(g_ck_st_buf, "part=foot") {
                        let head_b = world::get_block_dim(w, dim, nx + fdx, ny, nz + fdz);
                        if !same_block_name(head_b, nb) {
                            unsupported = true;
                            drop_loot = false;
                        }
                    } else if has_substring(g_ck_st_buf, "part=head") {
                        let foot_b = world::get_block_dim(w, dim, nx - fdx, ny, nz - fdz);
                        if !same_block_name(foot_b, nb) {
                            unsupported = true;
                            drop_loot = false;
                        }
                    }
                }
            } else if (cf & CF_FACE_MOUNTED) != 0 {
                g_ck_st_buf.clear();
                blocks::append_canonical_state(nb, g_ck_st_buf);
                if has_substring(g_ck_st_buf, "face=floor") {
                    if !is_support_below(world::get_block_dim(w, dim, nx, ny - 1, nz)) {
                        unsupported = true;
                    }
                } else if has_substring(g_ck_st_buf, "face=ceiling") {
                    if !blocks::is_solid(world::get_block_dim(w, dim, nx, ny + 1, nz)) {
                        unsupported = true;
                    }
                } else {
                    let fdx, _, fdz = facing_offset_from_state(g_ck_st_buf);
                    if (fdx != 0 || fdz != 0) && !blocks::is_solid(world::get_block_dim(w, dim, nx - fdx, ny, nz - fdz)) {
                        unsupported = true;
                    }
                }
            } else if (cf & CF_LANTERN) != 0 {
                g_ck_st_buf.clear();
                blocks::append_canonical_state(nb, g_ck_st_buf);
                if has_substring(g_ck_st_buf, "hanging=true") {
                    let above = world::get_block_dim(w, dim, nx, ny + 1, nz);
                    if blocks::is_air_like(above) || blocks::is_fluid(above) {
                        unsupported = true;
                    }
                } else {
                    if !is_support_below(world::get_block_dim(w, dim, nx, ny - 1, nz)) {
                        unsupported = true;
                    }
                }
            } else if (cf & CF_WALL_AWAY) != 0 {
                g_ck_st_buf.clear();
                blocks::append_canonical_state(nb, g_ck_st_buf);
                let fdx, _, fdz = facing_offset_from_state(g_ck_st_buf);
                if fdx != 0 || fdz != 0 {
                    if !blocks::is_solid(world::get_block_dim(w, dim, nx - fdx, ny, nz - fdz)) {
                        unsupported = true;
                    }
                } else if !has_any_solid_neighbor_dim(w, dim, nx, ny, nz) {
                    unsupported = true;
                }
            } else if (cf & CF_WALL_HANGING_SIGN) != 0 {
                g_ck_st_buf.clear();
                blocks::append_canonical_state(nb, g_ck_st_buf);
                let fdx, _, fdz = facing_offset_from_state(g_ck_st_buf);
                if fdx != 0 || fdz != 0 {
                    let s1 = world::get_block_dim(w, dim, nx + fdz, ny, nz + fdx);
                    let s2 = world::get_block_dim(w, dim, nx - fdz, ny, nz - fdx);
                    if !blocks::is_solid(s1) && !blocks::is_solid(s2) {
                        unsupported = true;
                    }
                } else if !has_any_solid_neighbor_dim(w, dim, nx, ny, nz) {
                    unsupported = true;
                }
            } else if (cf & CF_VINE) != 0 {
                let above = world::get_block_dim(w, dim, nx, ny + 1, nz);
                if !has_any_solid_neighbor_dim(w, dim, nx, ny, nz) && !same_block_name(above, nb) && !blocks::is_solid(above) {
                    unsupported = true;
                    drop_loot = false;
                }
            } else if (cf & CF_CACTUS) != 0 {
                let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                if (!blocks::is_solid(below) && !is_cactus(below)) || is_cactus_crowded_dim(w, dim, nx, ny, nz) {
                    unsupported = true;
                }
            } else if (cf & CF_CARPET) != 0 {
                if blocks::is_air_like(world::get_block_dim(w, dim, nx, ny - 1, nz)) {
                    unsupported = true;
                }
            } else if (cf & CF_RAIL) != 0 {
                let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                if !is_support_below(below) {
                    unsupported = true;
                } else {
                    g_ck_st_buf.clear();
                    blocks::append_canonical_state(nb, g_ck_st_buf);
                    let adx, adz = ascending_rail_offset_from_state(g_ck_st_buf);
                    if (adx != 0 || adz != 0) && !is_support_below(world::get_block_dim(w, dim, nx + adx, ny, nz + adz)) {
                        unsupported = true;
                    }
                }
            } else if (cf & CF_LILY_PAD) != 0 {
                let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                var on_support = below == blocks::WATER || blocks::is_bubble_column(below) ||
                                 blocks::is_waterlogged(below) || below == blocks::ICE;
                if !on_support {
                    g_ck_nb_st_buf.clear();
                    blocks::append_name(below, g_ck_nb_st_buf);
                    on_support = g_ck_nb_st_buf == "minecraft:frosted_ice";
                }
                if !on_support {
                    unsupported = true;
                }
            } else if (cf & CF_REQ_SOLID) != 0 {
                let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                if !is_support_below(below) && !same_block_name(below, nb) {
                    unsupported = true;
                }
            } else if (cf & CF_REQ_ABOVE) != 0 {
                let above = world::get_block_dim(w, dim, nx, ny + 1, nz);
                if !blocks::is_solid(above) && !same_block_name(above, nb) {
                    unsupported = true;
                }
            }
            if unsupported {
                world::set_block_dim(w, dim, nx, ny, nz, blocks::AIR);
                out.push(PoppedBlock { x: nx, y: ny, z: nz, old_state: nb, drop_loot: drop_loot, dim: dim });
                popped++;
                g_ck_bfs_queue.push(SupportPos { x: nx, y: ny, z: nz });
            }
        }
    }
    return popped;
}

// 6-directional BFS support cascade from changed block (x, y, z) in Overworld.
fn cascade_support_break_collect(w: world::World&, x: i32, y: i32, z: i32, out: PoppedBlock[>..]&) -> i32 {
    return cascade_support_break_collect_dim(w, world::DIM_OVERWORLD, x, y, z, out);
}

// 6-directional BFS support cascade from broken block (x, y, z) in `dim`. Returns count of popped blocks.
fn cascade_support_break_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32) -> i32 {
    g_ck_popped_buf.clear();
    return cascade_support_break_collect_dim(w, dim, x, y, z, g_ck_popped_buf);
}

// 6-directional BFS support cascade from broken block (x, y, z) in Overworld. Returns count of popped blocks.
fn cascade_support_break(w: world::World&, x: i32, y: i32, z: i32) -> i32 {
    return cascade_support_break_dim(w, world::DIM_OVERWORLD, x, y, z);
}
