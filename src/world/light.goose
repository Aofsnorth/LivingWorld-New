// Skylight column pass and BFS blocklight propagation engine.
namespace light;

import std;
import gameplay.blocks;
import world.chunk;

struct LightNode {
    x:     u8,
    y:     i16,
    z:     u8,
    level: u8,
}

fn compute_skylight(c: chunk::Chunk&) {
    for lz in 16 {
        for lx in 16 {
            var sky: i32 = 15;
            var y = chunk::MAX_Y;
            while y >= chunk::MIN_Y {
                let idx = chunk::block_index(lx as i32, y, lz as i32);
                let op = blocks::light_opacity(c.blocks[idx]) as i32;
                if op >= 15 {
                    sky = 0;
                } else if op > 0 {
                    sky -= op;
                    if sky < 0 { sky = 0; }
                }
                c.sky_light[idx] = sky as u8;
                y--;
            }
        }
    }
}

fn compute_blocklight(c: chunk::Chunk&) {
    var queue: LightNode[>..] = [];
    for i in chunk::CHUNK_VOLUME {
        c.block_light[i] = 0;
    }
    // Seed emitters
    for y_off in chunk::HEIGHT {
        let y = chunk::MIN_Y + y_off;
        for lz in 16 {
            for lx in 16 {
                let idx = chunk::block_index(lx as i32, y, lz as i32);
                let em = blocks::light_emission(c.blocks[idx]);
                if em > 0 {
                    c.block_light[idx] = em;
                    queue.push(LightNode { x: lx as u8, y: y as i16, z: lz as u8, level: em });
                }
            }
        }
    }

    let dirs_x: i32[6] = [1, -1, 0, 0, 0, 0];
    let dirs_y: i32[6] = [0, 0, 1, -1, 0, 0];
    let dirs_z: i32[6] = [0, 0, 0, 0, 1, -1];

    var head: i64 = 0;
    while head < queue.len {
        let cur = queue[head];
        head++;
        if cur.level <= 1 { continue; }
        let next_lvl = cur.level - 1;
        for d in 6 {
            let nx = cur.x + dirs_x[d];
            let ny = cur.y + dirs_y[d];
            let nz = cur.z + dirs_z[d];
            if !chunk::in_bounds(nx, ny, nz) { continue; }
            let nidx = chunk::block_index(nx, ny, nz);
            if blocks::light_opacity(c.blocks[nidx]) >= 15 { continue; }
            if c.block_light[nidx] < next_lvl {
                c.block_light[nidx] = next_lvl;
                queue.push(LightNode { x: nx as u8, y: ny as i16, z: nz as u8, level: next_lvl });
            }
        }
    }
}

fn recompute_all(c: chunk::Chunk&) {
    compute_skylight(c);
    compute_blocklight(c);
}
