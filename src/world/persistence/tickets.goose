// Java 26.3 Chunk Ticket & Load-Level Engine (EntityTicking <=31, BlockTicking 32, Border 33, Unloaded >=34).
//
// Public invariants:
// - Load levels follow strict monotonic bands (`<= 31` EntityTicking, `32` BlockTicking, `33` Border, `>= 34` Inaccessible).
// - `player_ticket_level` clamps `sim_distance` to `[2..32]`; `ttl_ticks == 0` marks permanent tickets (`Portal = 300t`, `Unknown = 1t`).
namespace persistence;

import std;

const TICKET_LEVEL_ENTITY_TICKING: i32 = 31;
const TICKET_LEVEL_BLOCK_TICKING:  i32 = 32;
const TICKET_LEVEL_BORDER:         i32 = 33;
const TICKET_LEVEL_MAX_LOADED:     i32 = 33;
const TICKET_LEVEL_UNLOADED:       i32 = 34;

const PORTAL_TICKET_TTL_TICKS:  i64 = 300;
const UNKNOWN_TICKET_TTL_TICKS: i64 = 1;

enum ChunkLoadStatus {
    Inaccessible,
    Border,
    BlockTicking,
    EntityTicking,
}

enum TicketKind {
    Start,
    Dragon,
    Player,
    Forced,
    Light,
    Portal,
    Unknown,
}

struct ChunkTicket {
    kind:         TicketKind = TicketKind.Player,
    cx:           i32        = 0,
    cz:           i32        = 0,
    level:        i32        = 33,
    created_tick: i64        = 0,
    ttl_ticks:    i64        = 0, // 0 = permanent until removed
    active:       bool       = false,
}

struct TicketManager {
    tickets: ChunkTicket[>..] = [],
}

fn ticket_default_ttl(kind: TicketKind) -> i64 {
    return match kind {
        Portal => PORTAL_TICKET_TTL_TICKS,
        Unknown => UNKNOWN_TICKET_TTL_TICKS,
        _ => 0,
    };
}

fn level_to_status(level: i32) -> ChunkLoadStatus {
    if level <= TICKET_LEVEL_ENTITY_TICKING { return ChunkLoadStatus.EntityTicking; }
    if level == TICKET_LEVEL_BLOCK_TICKING { return ChunkLoadStatus.BlockTicking; }
    if level == TICKET_LEVEL_BORDER { return ChunkLoadStatus.Border; }
    return ChunkLoadStatus.Inaccessible;
}

fn chebyshev_dist(cx1: i32, cz1: i32, cx2: i32, cz2: i32) -> i32 {
    let dx = if cx1 >= cx2 { cx1 - cx2 } else { cx2 - cx1 };
    let dz = if cz1 >= cz2 { cz1 - cz2 } else { cz2 - cz1 };
    return if dx > dz { dx } else { dz };
}

fn player_ticket_level(sim_distance: i32) -> i32 {
    let clamped = if sim_distance < 2 { 2 } else if sim_distance > 32 { 32 } else { sim_distance };
    return TICKET_LEVEL_MAX_LOADED - clamped;
}

fn ticket_add(tm: TicketManager&, kind: TicketKind, cx: i32, cz: i32, level: i32, now_tick: i64) {
    let ttl = ticket_default_ttl(kind);
    for &t in tm.tickets {
        if t.active && t.kind == kind && t.cx == cx && t.cz == cz {
            if level < t.level { t.level = level; }
            t.created_tick = now_tick;
            t.ttl_ticks = ttl;
            return;
        }
    }
    for &t in tm.tickets {
        if !t.active {
            t = ChunkTicket {
                kind:         kind,
                cx:           cx,
                cz:           cz,
                level:        level,
                created_tick: now_tick,
                ttl_ticks:    ttl,
                active:       true,
            };
            return;
        }
    }
    tm.tickets.push(ChunkTicket {
        kind:         kind,
        cx:           cx,
        cz:           cz,
        level:        level,
        created_tick: now_tick,
        ttl_ticks:    ttl,
        active:       true,
    });
}

fn ticket_remove(tm: TicketManager&, kind: TicketKind, cx: i32, cz: i32) -> bool {
    for &t in tm.tickets {
        if t.active && t.kind == kind && t.cx == cx && t.cz == cz {
            t.active = false;
            return true;
        }
    }
    return false;
}

fn ticket_purge_expired(tm: TicketManager&, now_tick: i64) -> i32 {
    var removed: i32 = 0;
    for &t in tm.tickets {
        if !t.active || t.ttl_ticks <= 0 { continue; }
        if now_tick - t.created_tick >= t.ttl_ticks {
            t.active = false;
            removed++;
        }
    }
    return removed;
}

fn chunk_ticket_level(tm: TicketManager&, cx: i32, cz: i32) -> i32 {
    var best: i32 = TICKET_LEVEL_UNLOADED;
    for &t in tm.tickets {
        if !t.active { continue; }
        let dist = chebyshev_dist(cx, cz, t.cx, t.cz);
        let eff = t.level + dist;
        if eff < best { best = eff; }
    }
    return best;
}

fn chunk_load_status(tm: TicketManager&, cx: i32, cz: i32) -> ChunkLoadStatus {
    return level_to_status(chunk_ticket_level(tm, cx, cz));
}
