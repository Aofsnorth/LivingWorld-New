// Vanilla random tick engine (randomTickSpeed = 3 per section per tick):
// grass spread/decay, ice melting, leaf decay, crop & sugar cane growth.
namespace randomticks;

import std;
import gameplay.blocks;
import world.chunk;
import world.world;

const DEFAULT_RANDOM_TICK_SPEED: i32 = 3;

fn tick_block(w: world::World&, r: rng&, x: i32, y: i32, z: i32) {
    let id = world::get_block(w, x, y, z);
    if id == blocks::AIR { return; }

    if id == blocks::GRASS_BLOCK {
        let above = world::get_block(w, x, y + 1, z);
        if blocks::light_opacity(above) >= 15 {
            // Suffocate grass under opaque block
            world::set_block(w, x, y, z, blocks::DIRT);
            return;
        }
        // Try spreading grass to a random nearby dirt block
        for _ in 4 {
            let nx = x + (r.rand_int(3) as i32) - 1;
            let ny = y + (r.rand_int(5) as i32) - 3;
            let nz = z + (r.rand_int(3) as i32) - 1;
            if world::get_block(w, nx, ny, nz) == blocks::DIRT {
                let nabove = world::get_block(w, nx, ny + 1, nz);
                if blocks::light_opacity(nabove) < 15 && !blocks::is_liquid(nabove) {
                    world::set_block(w, nx, ny, nz, blocks::GRASS_BLOCK);
                }
            }
        }
    } else if id == blocks::ICE {
        // Melt ice if adjacent to a strong light source (torch/lava/glowstone)
        let dirs_x: i32[6] = [1, -1, 0, 0, 0, 0];
        let dirs_y: i32[6] = [0, 0, 1, -1, 0, 0];
        let dirs_z: i32[6] = [0, 0, 0, 0, 1, -1];
        for d in 6 {
            let nb = world::get_block(w, x + dirs_x[d], y + dirs_y[d], z + dirs_z[d]);
            if blocks::light_emission(nb) >= 11 {
                world::set_block(w, x, y, z, blocks::WATER);
                return;
            }
        }
    } else if id == blocks::SUGAR_CANE || id == blocks::CACTUS {
        // Grow up to 3 blocks tall when air above
        if world::get_block(w, x, y + 1, z) == blocks::AIR {
            var h: i32 = 1;
            while h < 3 && world::get_block(w, x, y - h, z) == id { h++; }
            if h < 3 && r.rand_int(4) == 0 {
                world::set_block(w, x, y + 1, z, id);
            }
        }
    }
}

fn tick_world(w: world::World&, r: rng&, speed: i32) {
    let sp = if speed > 0 { speed } else { DEFAULT_RANDOM_TICK_SPEED };
    let nchunks = w.chunks.len;
    for ci in nchunks {
        let cx = w.chunks[ci].cx;
        let cz = w.chunks[ci].cz;
        for sec in chunk::SECTIONS {
            for _ in sp {
                let lx = r.rand_int(16) as i32;
                let ly = chunk::MIN_Y + sec * 16 + (r.rand_int(16) as i32);
                let lz = r.rand_int(16) as i32;
                tick_block(w, r, cx * 16 + lx, ly, cz * 16 + lz);
            }
        }
    }
}
