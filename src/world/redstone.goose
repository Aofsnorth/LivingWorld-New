// Redstone signal propagation (0..15) and replaceable-block predicate.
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

fn is_replaceable(id: u16) -> bool {
    return id == blocks::AIR || id == blocks::WATER || id == blocks::LAVA || id == blocks::SHORT_GRASS;
}

fn is_power_source(id: u16) -> bool {
    return id == blocks::REDSTONE_TORCH;
}

// Propagates redstone power (up to 15 blocks) from (sx, sy, sz) and lights/unlights adjacent lamps.
fn propagate_from(w: world::World&, sx: i32, sy: i32, sz: i32) -> i32 {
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
                lamps_updated++;
            } else if nb == blocks::REDSTONE_LAMP_LIT && cur.power == 0 {
                world::set_block(w, nx, ny, nz, blocks::REDSTONE_LAMP);
                lamps_updated++;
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
