// Redstone signal propagation (0..15), lamp lighting, TNT ignition, and replaceable-block predicate.
namespace redstone;

import std;
import gameplay.blocks;
import world.world;

struct SignalNode {
    x:     i32,
    y:     i32,
    z:     i32,
    power: u8,
}

struct ChangedBlock {
    x:     i32,
    y:     i32,
    z:     i32,
    state: u16,
}

fn is_replaceable(id: u16) -> bool {
    return id == blocks::AIR || id == blocks::WATER || id == blocks::LAVA || id == blocks::SHORT_GRASS;
}

fn is_power_source(id: u16) -> bool {
    return id == blocks::REDSTONE_TORCH;
}

fn is_redstone_block(id: u16) -> bool {
    return id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE || id == blocks::REDSTONE_LAMP || id == blocks::REDSTONE_LAMP_LIT || id == blocks::TNT;
}

// Propagates redstone power (up to 15 blocks) from (sx, sy, sz), recording lamp state flips and ignited TNT blocks.
fn propagate_collect(
    w:        world::World&,
    sx:       i32,
    sy:       i32,
    sz:       i32,
    changed:  ChangedBlock[>..]&,
    tnt_hits: ChangedBlock[>..]&,
) -> i32 {
    let src = world::get_block(w, sx, sy, sz);
    let init_power: u8 = if is_power_source(src) { 15 } else { 0 };
    var queue: SignalNode[>..] = [];
    queue.push(SignalNode { x: sx, y: sy, z: sz, power: init_power });

    let dx6: i32[6] = [1, -1, 0, 0, 0, 0];
    let dy6: i32[6] = [0, 0, 1, -1, 0, 0];
    let dz6: i32[6] = [0, 0, 0, 0, 1, -1];

    var lamps_updated: i32 = 0;
    var head:          i64 = 0;
    while head < queue.len && head < 256 {
        let cur = queue[head];
        head++;
        for d in 6 {
            let nx = cur.x + dx6[d];
            let ny = cur.y + dy6[d];
            let nz = cur.z + dz6[d];
            let nb = world::get_block(w, nx, ny, nz);

            if nb == blocks::REDSTONE_LAMP && cur.power > 0 {
                world::set_block(w, nx, ny, nz, blocks::REDSTONE_LAMP_LIT);
                changed.push(ChangedBlock { x: nx, y: ny, z: nz, state: blocks::REDSTONE_LAMP_LIT });
                lamps_updated++;
            } else if nb == blocks::REDSTONE_LAMP_LIT && cur.power == 0 {
                world::set_block(w, nx, ny, nz, blocks::REDSTONE_LAMP);
                changed.push(ChangedBlock { x: nx, y: ny, z: nz, state: blocks::REDSTONE_LAMP });
                lamps_updated++;
            } else if nb == blocks::TNT && cur.power > 0 {
                var already = false;
                for t in tnt_hits {
                    if t.x == nx && t.y == ny && t.z == nz {
                        already = true;
                        break;
                    }
                }
                if !already {
                    tnt_hits.push(ChangedBlock { x: nx, y: ny, z: nz, state: blocks::TNT });
                }
            } else if nb == blocks::REDSTONE_WIRE && cur.power > 1 {
                let next_p = cur.power - 1;
                var seen = false;
                for prev in queue {
                    if prev.x == nx && prev.y == ny && prev.z == nz && prev.power >= next_p {
                        seen = true;
                        break;
                    }
                }
                if !seen {
                    queue.push(SignalNode { x: nx, y: ny, z: nz, power: next_p });
                }
            }
        }
    }
    return lamps_updated;
}

// Convenience wrapper that propagates redstone power and returns the count of updated lamps.
fn propagate_from(w: world::World&, sx: i32, sy: i32, sz: i32) -> i32 {
    var changed:  ChangedBlock[>..] = [];
    var tnt_hits: ChangedBlock[>..] = [];
    return propagate_collect(w, sx, sy, sz, changed, tnt_hits);
}
