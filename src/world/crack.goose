// Block mining crack-stage tracker (0..9) and block support dependency rules.
namespace crack;

import std;
import gameplay.blocks;
import world.world;

struct CrackEntry {
    breaker_id: i32,
    x:          i32,
    y:          i32,
    z:          i32,
    stage:      i8, // 0..9, -1 = cleared
    ticks_left: i32,
}

root struct Tracker {
    entries: CrackEntry[>..<] = [],
}

fn update_stage(t: Tracker&, breaker_id: i32, x: i32, y: i32, z: i32, stage: i8) {
    let clamped: i8 = if stage < 0 { -1 } else if stage > 9 { 9 } else { stage };
    for &e in t.entries {
        if e.breaker_id == breaker_id {
            e.x = x;
            e.y = y;
            e.z = z;
            e.stage = clamped;
            e.ticks_left = if clamped < 0 { 0 } else { 40 };
            return;
        }
    }
    if clamped >= 0 {
        t.entries.push(CrackEntry { breaker_id: breaker_id, x: x, y: y, z: z, stage: clamped, ticks_left: 40 });
    }
}

fn tick(t: Tracker&) {
    for &e in t.entries {
        if e.ticks_left > 0 {
            e.ticks_left--;
            if e.ticks_left == 0 { e.stage = -1; }
        }
    }
}

fn requires_solid_below(id: u16) -> bool {
    return id == blocks::TORCH || id == blocks::REDSTONE_TORCH || id == blocks::REDSTONE_WIRE ||
           id == blocks::SHORT_GRASS || id == blocks::WHEAT || id == blocks::SUGAR_CANE || id == blocks::CACTUS;
}

// Breaks unsupported dependent blocks directly above (x, y, z). Returns count popped.
fn cascade_support_break(w: world::World&, x: i32, y: i32, z: i32) -> i32 {
    var popped: i32 = 0;
    var cy = y + 1;
    while cy <= 319 {
        let above = world::get_block(w, x, cy, z);
        if requires_solid_below(above) {
            let below = world::get_block(w, x, cy - 1, z);
            if !blocks::is_solid(below) && below != above {
                world::set_block(w, x, cy, z, blocks::AIR);
                popped++;
                cy++;
                continue;
            }
        }
        break;
    }
    return popped;
}
