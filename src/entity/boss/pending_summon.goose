// Deferred boss summon queue bridging protocol command handlers to the server boss-raid loop.
namespace boss;

import math;

const BOSS_SUMMON_WITHER:       u8 = 1;
const BOSS_SUMMON_ENDER_DRAGON: u8 = 2;

struct PendingBossSummon {
    kind: u8  = 0,
    x:    f64 = 0.0,
    y:    f64 = 0.0,
    z:    f64 = 0.0,
    dim:  i32 = 0,
}

var g_pending_boss_summons: PendingBossSummon[>..] = [];

fn enqueue_boss_summon_dim(kind: u8, x: f64, y: f64, z: f64, dim: i32) -> bool {
    if kind != BOSS_SUMMON_WITHER && kind != BOSS_SUMMON_ENDER_DRAGON { return false; }
    if !is_finite(x) || !is_finite(y) || !is_finite(z) { return false; }
    if dim != -1 && dim != 0 && dim != 1 { return false; }
    if g_pending_boss_summons.len >= 32 { return false; }
    g_pending_boss_summons.push(PendingBossSummon { kind: kind, x: x, y: y, z: z, dim: dim });
    return true;
}

fn enqueue_boss_summon(kind: u8, x: f64, y: f64, z: f64) -> bool {
    return enqueue_boss_summon_dim(kind, x, y, z, 0);
}

fn has_pending_boss_summons() -> bool {
    return g_pending_boss_summons.len > 0;
}

fn drain_pending_boss_summons(out: PendingBossSummon[>..]&) {
    for pb in g_pending_boss_summons {
        out.push(pb);
    }
    g_pending_boss_summons.clear();
}
