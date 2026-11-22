// Server-authoritative anti-cheat checks: speed, flight, reach, and packet rate.
namespace anticheat;

import std;
import math;

struct Profile {
    violations:       i32 = 0,
    air_ticks:        i32 = 0,
    packets_this_sec: i32 = 0,
}

const MAX_REACH_SURVIVAL:  f64 = 6.0;
const MAX_SPEED_PER_TICK:  f64 = 0.85; // generous sprint + jump buffer
const MAX_AIR_TICKS:       i32 = 80;
const MAX_PACKETS_PER_SEC: i32 = 200;

fn check_reach(px: f64, py: f64, pz: f64, tx: f64, ty: f64, tz: f64, creative: bool, prof: Profile&) -> bool {
    let limit = if creative { 7.5 } else { MAX_REACH_SURVIVAL };
    let dx = px - tx;
    let dy = py - ty;
    let dz = pz - tz;
    if dx * dx + dy * dy + dz * dz > limit * limit {
        prof.violations++;
        return false;
    }
    return true;
}

fn check_movement(dx: f64, dy: f64, dz: f64, on_ground: bool, creative: bool, prof: Profile&) -> bool {
    if creative {
        prof.air_ticks = 0;
        return true;
    }
    let horiz = sqrt(dx * dx + dz * dz);
    if horiz > MAX_SPEED_PER_TICK {
        prof.violations++;
        return false;
    }
    if on_ground || dy < -0.05 {
        prof.air_ticks = 0;
    } else {
        prof.air_ticks++;
        if prof.air_ticks > MAX_AIR_TICKS {
            prof.violations++;
            return false;
        }
    }
    return true;
}

fn check_packet_rate(prof: Profile&) -> bool {
    prof.packets_this_sec++;
    if prof.packets_this_sec > MAX_PACKETS_PER_SEC {
        prof.violations++;
        return false;
    }
    return true;
}
