// Event-driven cancellable plugin bus (100% edition-agnostic).
namespace plugin;

import std;

enum EventKind {
    ServerStart,
    ServerStop,
    PlayerJoin,
    PlayerLeave,
    BlockBreak,
    BlockPlace,
    Chat,
}

struct Event {
    kind:      EventKind,
    actor:     u8[..32]  = "",
    message:   u8[..128] = "",
    x:         i32       = 0,
    y:         i32       = 0,
    z:         i32       = 0,
    block_id:  u16       = 0,
    cancelled: bool      = false,
}

struct PluginInfo {
    name:               u8[..32],
    version:            u8[..16],
    enabled:            bool = true,
    cancel_block_break: bool = false,
}

root struct Bus {
    plugins:           PluginInfo[>..] = [],
    events_dispatched: i64             = 0,
}

fn register(bus: Bus&, name: const u8[:], ver: const u8[:]) {
    var p = PluginInfo { name: "", version: "", enabled: true };
    for i in name.len {
        if i < 32 { p.name.push(name[i]); }
    }
    for i in ver.len {
        if i < 16 { p.version.push(ver[i]); }
    }
    bus.plugins.push(p);
}

fn dispatch(bus: Bus&, ev: Event&) -> bool {
    bus.events_dispatched++;
    for p in bus.plugins {
        if !p.enabled { continue; }
        match ev.kind {
            BlockBreak => {
                if p.cancel_block_break { ev.cancelled = true; }
            },
            _ => {},
        }
        if ev.cancelled { return false; }
    }
    return !ev.cancelled;
}
