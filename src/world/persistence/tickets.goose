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
const TICKET_MAX_COUNT:         i64 = 4096;
const WPKT_I64_MAX:             i64 = 9223372036854775807;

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
    dim:          i32        = 0,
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

fn chebyshev_dist(cx1: i32, cz1: i32, cx2: i32, cz2: i32) -> i64 {
    let x1 = cx1 as i64;
    let x2 = cx2 as i64;
    let z1 = cz1 as i64;
    let z2 = cz2 as i64;
    let dx = if x1 >= x2 { x1 - x2 } else { x2 - x1 };
    let dz = if z1 >= z2 { z1 - z2 } else { z2 - z1 };
    return if dx > dz { dx } else { dz };
}

fn player_ticket_level(sim_distance: i32) -> i32 {
    let clamped = if sim_distance < 2 { 2 } else if sim_distance > 32 { 32 } else { sim_distance };
    return TICKET_LEVEL_MAX_LOADED - clamped;
}

fn wpkt_is_expired(created_tick: i64, ttl_ticks: i64, now_tick: i64) -> bool {
    if ttl_ticks <= 0 { return false; }
    if created_tick > WPKT_I64_MAX - ttl_ticks { return false; }
    return now_tick >= created_tick + ttl_ticks;
}

fn ticket_add_dim(tm: TicketManager&, dim: i32, kind: TicketKind, cx: i32, cz: i32, level: i32, now_tick: i64) {
    let ttl = ticket_default_ttl(kind);
    for &t in tm.tickets {
        if t.active && t.dim == dim && t.kind == kind && t.cx == cx && t.cz == cz {
            if wpkt_is_expired(t.created_tick, t.ttl_ticks, now_tick) || level < t.level {
                t.level = level;
            }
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
                dim:          dim,
            };
            return;
        }
    }
    if tm.tickets.len >= TICKET_MAX_COUNT {
        return;
    }
    tm.tickets.push(ChunkTicket {
        kind:         kind,
        cx:           cx,
        cz:           cz,
        level:        level,
        created_tick: now_tick,
        ttl_ticks:    ttl,
        active:       true,
        dim:          dim,
    });
}

fn ticket_add(tm: TicketManager&, kind: TicketKind, cx: i32, cz: i32, level: i32, now_tick: i64) {
    ticket_add_dim(tm, 0, kind, cx, cz, level, now_tick);
}

fn ticket_remove_dim(tm: TicketManager&, dim: i32, kind: TicketKind, cx: i32, cz: i32) -> bool {
    var removed = false;
    for &t in tm.tickets {
        if t.active && t.dim == dim && t.kind == kind && t.cx == cx && t.cz == cz {
            t.active = false;
            removed = true;
        }
    }
    return removed;
}

fn ticket_remove(tm: TicketManager&, kind: TicketKind, cx: i32, cz: i32) -> bool {
    return ticket_remove_dim(tm, 0, kind, cx, cz);
}

fn ticket_purge_expired_dim(tm: TicketManager&, dim: i32, now_tick: i64) -> i32 {
    var removed: i32 = 0;
    for &t in tm.tickets {
        if !t.active || t.dim != dim { continue; }
        if wpkt_is_expired(t.created_tick, t.ttl_ticks, now_tick) {
            t.active = false;
            removed++;
        }
    }
    return removed;
}

fn ticket_purge_expired(tm: TicketManager&, now_tick: i64) -> i32 {
    var removed: i32 = 0;
    for &t in tm.tickets {
        if !t.active { continue; }
        if wpkt_is_expired(t.created_tick, t.ttl_ticks, now_tick) {
            t.active = false;
            removed++;
        }
    }
    return removed;
}

fn chunk_ticket_level_dim(tm: TicketManager&, dim: i32, cx: i32, cz: i32) -> i32 {
    var best: i32 = TICKET_LEVEL_UNLOADED;
    for &t in tm.tickets {
        if !t.active || t.dim != dim { continue; }
        let dist = chebyshev_dist(cx, cz, t.cx, t.cz);
        let eff = t.level + dist;
        if eff < best {
            best = eff as i32;
        }
    }
    return best;
}

fn chunk_ticket_level(tm: TicketManager&, cx: i32, cz: i32) -> i32 {
    return chunk_ticket_level_dim(tm, 0, cx, cz);
}

fn chunk_load_status_dim(tm: TicketManager&, dim: i32, cx: i32, cz: i32) -> ChunkLoadStatus {
    return level_to_status(chunk_ticket_level_dim(tm, dim, cx, cz));
}

fn chunk_load_status(tm: TicketManager&, cx: i32, cz: i32) -> ChunkLoadStatus {
    return chunk_load_status_dim(tm, 0, cx, cz);
}
