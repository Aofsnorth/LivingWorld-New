// O(N) Spatial Hash Grid for smooth entity-to-entity collision pushing.
namespace spatial;

import std;
import math;

const GRID_BUCKETS: i64 = 128;
const CELL_SIZE:    f64 = 2.0;

struct Body {
    id:     i32,
    x:      f64,
    y:      f64,
    z:      f64,
    radius: f64 = 0.3,
    push_x: f64 = 0.0,
    push_z: f64 = 0.0,
}

fn cell_hash(cx: i32, cz: i32) -> i64 {
    let h = ((cx as i64) * 73856093) ^ ((cz as i64) * 19349663);
    return h % GRID_BUCKETS;
}

// Resolves soft collision pushes across all bodies in O(N) average time using a flat spatial hash.
fn resolve_pushes(bodies: Body[:]) {
    var head: i32[128] = [-1; 128];
    var next: i32[>..] = [];
    for _ in bodies.len { next.push(-1); }

    for i in bodies.len {
        let cx = floor(bodies[i].x / CELL_SIZE) as i32;
        let cz = floor(bodies[i].z / CELL_SIZE) as i32;
        let b = cell_hash(cx, cz);
        next[i] = head[b];
        head[b] = i as i32;
    }

    for i in bodies.len {
        let cx = floor(bodies[i].x / CELL_SIZE) as i32;
        let cz = floor(bodies[i].z / CELL_SIZE) as i32;
        var dz: i32 = -1;
        while dz <= 1 {
            var dx: i32 = -1;
            while dx <= 1 {
                let b = cell_hash(cx + dx, cz + dz);
                var j = head[b];
                while j >= 0 {
                    if j != i {
                        let ox = bodies[i].x - bodies[j].x;
                        let oy = abs(bodies[i].y - bodies[j].y);
                        let oz = bodies[i].z - bodies[j].z;
                        let min_d = bodies[i].radius + bodies[j].radius;
                        if oy < 1.8 {
                            let d2 = ox * ox + oz * oz;
                            if d2 > 0.0001 && d2 < min_d * min_d {
                                let d = sqrt(d2);
                                let strength = (min_d - d) * 0.25 / d;
                                bodies[i].push_x += ox * strength;
                                bodies[i].push_z += oz * strength;
                            }
                        }
                    }
                    j = next[j];
                }
                dx++;
            }
            dz++;
        }
    }
}
