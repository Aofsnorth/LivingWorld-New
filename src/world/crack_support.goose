// Block mining crack-stage manager (0..9), vanilla Java 26.3 break speed / tool tiers / harvest gating,
// and BFS block support cascade rules.
//
// Public invariants:
// - Support bitmasks are lazily memoized per canonical `u16` block state ID in `g_crack_flag_cache` (`CF_CACHED`).
// - `same_block_name` treats distinct air-like states as non-matching unless their state IDs are equal.
namespace crack;

import std;
import gameplay.blocks;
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

fn same_block_name(a: u16, b: u16) -> bool {
    if a == b { return true; }
    if blocks::is_air_like(a) || blocks::is_air_like(b) { return false; }
    var na: u8[>..] = [];
    var nb: u8[>..] = [];
    blocks::append_name(a, na);
    blocks::append_name(b, nb);
    return na == nb;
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

const CF_SUPPORT_BELOW: u16 = 0x0001;
const CF_REQ_SOLID:     u16 = 0x0002;
const CF_WALL_AWAY:     u16 = 0x0004;
const CF_VINE:          u16 = 0x0008;
const CF_REQ_ABOVE:     u16 = 0x0010;
const CF_DOOR:          u16 = 0x0020;
const CF_BED:           u16 = 0x0040;
const CF_FACE_MOUNTED:  u16 = 0x0080;
const CF_LANTERN:       u16 = 0x0100;
const CF_LILY_PAD:      u16 = 0x0200;
const CF_CACHED:        u16 = 0x8000;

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
    var name: u8[>..] = [];
    blocks::append_name(id, name);

    if !blocks::is_fluid(id) {
        if blocks::is_solid(id) || name == "minecraft:farmland" || name == "minecraft:dirt_path" ||
           name == "minecraft:mud" || name == "minecraft:soul_sand" || name == "minecraft:scaffolding" ||
           name == "minecraft:hopper" || ends_with(name, "_fence") || ends_with(name, "_wall") ||
           ends_with(name, "_glass") {
            f |= CF_SUPPORT_BELOW;
        } else if ends_with(name, "_slab") {
            var st: u8[>..] = [];
            blocks::append_canonical_state(id, st);
            if has_substring(st, "type=top") || has_substring(st, "type=double") { f |= CF_SUPPORT_BELOW; }
        } else if ends_with(name, "_stairs") {
            var st: u8[>..] = [];
            blocks::append_canonical_state(id, st);
            if has_substring(st, "half=top") { f |= CF_SUPPORT_BELOW; }
        }
    }

    if is_door_name(name) { f |= CF_DOOR; }
    if ends_with(name, "_bed") { f |= CF_BED; }
    if name == "minecraft:lever" || ends_with(name, "_button") { f |= CF_FACE_MOUNTED; }
    if name == "minecraft:lantern" || name == "minecraft:soul_lantern" { f |= CF_LANTERN; }
    if is_wall_attached_facing_away(name) { f |= CF_WALL_AWAY; }
    if name == "minecraft:vine" { f |= CF_VINE; }
    if name == "minecraft:lily_pad" { f |= CF_LILY_PAD; }

    if id == blocks::TORCH || id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE ||
       id == blocks::SHORT_GRASS || id == blocks::WHEAT || id == blocks::SUGAR_CANE ||
       id == blocks::CACTUS || id == blocks::SNOW || id == blocks::SEAGRASS ||
       has_substring(name, "_carpet") || has_substring(name, "pressure_plate") ||
       has_substring(name, "rail") || has_substring(name, "_sapling") ||
       has_substring(name, "_propagule") || has_substring(name, "repeater") ||
       has_substring(name, "comparator") ||
       name == "minecraft:cornflower" || name == "minecraft:torchflower" ||
       name == "minecraft:torchflower_crop" || name == "minecraft:wildflowers" ||
       name == "minecraft:sunflower" || name == "minecraft:flowering_azalea" ||
       has_substring(name, "poppy") || has_substring(name, "dandelion") ||
       has_substring(name, "tulip") || has_substring(name, "orchid") ||
       has_substring(name, "allium") || has_substring(name, "azure_bluet") ||
       has_substring(name, "oxeye_daisy") || has_substring(name, "lily_of_the_valley") ||
       has_substring(name, "wither_rose") || has_substring(name, "fern") ||
       name == "minecraft:brown_mushroom" || name == "minecraft:red_mushroom" ||
       has_substring(name, "red_shrub") || name == "minecraft:bamboo" ||
       name == "minecraft:kelp" || name == "minecraft:kelp_plant" ||
       has_substring(name, "twisting_vines") ||
       has_substring(name, "dead_bush") || has_substring(name, "sweet_berry_bush") ||
       has_substring(name, "pink_petals") || has_substring(name, "leaf_litter") ||
       has_substring(name, "carrots") || has_substring(name, "potatoes") ||
       has_substring(name, "beetroots") || has_substring(name, "nether_wart") ||
       has_substring(name, "candle") || has_substring(name, "cake") ||
       has_substring(name, "sea_pickle") ||
       has_substring(name, "potted_") || has_substring(name, "soul_torch") ||
       (has_substring(name, "_sign") && !has_substring(name, "_wall_sign") && !has_substring(name, "_hanging_sign")) ||
       (has_substring(name, "_banner") && !has_substring(name, "_wall_banner")) {
        f |= CF_REQ_SOLID;
    }

    if has_substring(name, "weeping_vines") || has_substring(name, "cave_vines") ||
       has_substring(name, "pale_hanging_moss") || has_substring(name, "hanging_roots") ||
       has_substring(name, "spore_blossom") ||
       (has_substring(name, "_hanging_sign") && !has_substring(name, "_wall_hanging_sign")) {
        f |= CF_REQ_ABOVE;
    }

    g_crack_flag_cache[idx] = f;
    return f;
}

fn is_support_below(id: u16) -> bool { return (crack_flags(id) & CF_SUPPORT_BELOW) != 0; }
fn requires_solid_below(id: u16) -> bool { return (crack_flags(id) & CF_REQ_SOLID) != 0; }
fn is_wall_attached(id: u16) -> bool { return (crack_flags(id) & (CF_WALL_AWAY | CF_VINE)) != 0; }
fn requires_support_above(id: u16) -> bool { return (crack_flags(id) & CF_REQ_ABOVE) != 0; }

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
    return blocks::is_solid(n1) || n1 == blocks::CACTUS ||
           blocks::is_solid(n2) || n2 == blocks::CACTUS ||
           blocks::is_solid(n3) || n3 == blocks::CACTUS ||
           blocks::is_solid(n4) || n4 == blocks::CACTUS;
}

// 6-directional BFS support cascade from changed block (x, y, z) in `dim`.
// Appends exact coordinates and prior state of every broken block into `out`.
fn cascade_support_break_collect_dim(w: world::World&, dim: i32, x: i32, y: i32, z: i32, out: PoppedBlock[>..]&) -> i32 {
    var queue: SupportPos[>..] = [];
    queue.push(SupportPos { x: x, y: y, z: z });

    let dx6: i32[6] = [0, 1, -1, 0, 0, 0];
    let dy6: i32[6] = [1, 0, 0, 0, 0, -1];
    let dz6: i32[6] = [0, 0, 0, 1, -1, 0];

    var popped: i32 = 0;
    var head:   i64 = 0;
    while head < queue.len && popped < 128 {
        let cur = queue[head];
        head++;
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            if ny < -64 || ny > 319 { continue; }
            let nb = world::get_block_dim(w, dim, nx, ny, nz);
            if blocks::is_air_like(nb) { continue; }

            var unsupported = false;
            var drop_loot = true;
            let cf = crack_flags(nb);

            if (cf & CF_DOOR) != 0 || blocks::is_double_plant(nb) {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                if has_substring(st, "half=upper") {
                    let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                    var bst: u8[>..] = [];
                    blocks::append_canonical_state(below, bst);
                    if !same_block_name(below, nb) || !has_substring(bst, "half=lower") {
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
                        var ast: u8[>..] = [];
                        blocks::append_canonical_state(above, ast);
                        if !same_block_name(above, nb) || !has_substring(ast, "half=upper") {
                            unsupported = true;
                            drop_loot = false;
                        }
                    }
                }
            } else if (cf & CF_BED) != 0 {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                let fdx, _, fdz = facing_offset_from_state(st);
                if fdx != 0 || fdz != 0 {
                    if has_substring(st, "part=foot") {
                        let head_b = world::get_block_dim(w, dim, nx + fdx, ny, nz + fdz);
                        if !same_block_name(head_b, nb) {
                            unsupported = true;
                            drop_loot = false;
                        }
                    } else if has_substring(st, "part=head") {
                        let foot_b = world::get_block_dim(w, dim, nx - fdx, ny, nz - fdz);
                        if !same_block_name(foot_b, nb) {
                            unsupported = true;
                            drop_loot = false;
                        }
                    }
                }
            } else if (cf & CF_FACE_MOUNTED) != 0 {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                if has_substring(st, "face=floor") {
                    if !is_support_below(world::get_block_dim(w, dim, nx, ny - 1, nz)) {
                        unsupported = true;
                    }
                } else if has_substring(st, "face=ceiling") {
                    if !blocks::is_solid(world::get_block_dim(w, dim, nx, ny + 1, nz)) {
                        unsupported = true;
                    }
                } else {
                    let fdx, _, fdz = facing_offset_from_state(st);
                    if (fdx != 0 || fdz != 0) && !blocks::is_solid(world::get_block_dim(w, dim, nx - fdx, ny, nz - fdz)) {
                        unsupported = true;
                    }
                }
            } else if (cf & CF_LANTERN) != 0 {
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                if has_substring(st, "hanging=true") {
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
                var st: u8[>..] = [];
                blocks::append_canonical_state(nb, st);
                let fdx, _, fdz = facing_offset_from_state(st);
                if fdx != 0 || fdz != 0 {
                    if !blocks::is_solid(world::get_block_dim(w, dim, nx - fdx, ny, nz - fdz)) {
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
            } else if nb == blocks::CACTUS {
                let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                if (!blocks::is_solid(below) && below != blocks::CACTUS) || is_cactus_crowded_dim(w, dim, nx, ny, nz) {
                    unsupported = true;
                }
            } else if (cf & CF_LILY_PAD) != 0 {
                let below = world::get_block_dim(w, dim, nx, ny - 1, nz);
                var on_support = below == blocks::WATER || blocks::is_bubble_column(below) ||
                                 blocks::is_waterlogged(below) || below == blocks::ICE;
                if !on_support {
                    var bname: u8[>..] = [];
                    blocks::append_name(below, bname);
                    on_support = bname == "minecraft:frosted_ice";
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
                queue.push(SupportPos { x: nx, y: ny, z: nz });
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
    var popped_list: PoppedBlock[>..] = [];
    return cascade_support_break_collect_dim(w, dim, x, y, z, popped_list);
}

// 6-directional BFS support cascade from broken block (x, y, z) in Overworld. Returns count of popped blocks.
fn cascade_support_break(w: world::World&, x: i32, y: i32, z: i32) -> i32 {
    return cascade_support_break_dim(w, world::DIM_OVERWORLD, x, y, z);
}
