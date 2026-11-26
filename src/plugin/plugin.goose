// Event-driven cancellable plugin bus (100% edition-agnostic) with all 17 Go
// LivingWorld event types, per-event handler subscriptions, and Host capability API.
namespace plugin;

import std;

enum EventKind {
    ServerStart,
    ServerStop,
    PlayerJoin,
    PlayerLeave,
    Chat,
    PlayerMove,
    PlayerInteract,
    BlockBreak,
    BlockPlace,
    PlayerAttack,
    EntityDamage,
    EntityDeath,
    PlayerCommand,
    ContainerClick,
    ItemDrop,
    ItemPickup,
    PlayerRespawn,
}

fn event_bit(k: EventKind) -> u32 {
    return match k {
        ServerStart => 1 << 0,
        ServerStop => 1 << 1,
        PlayerJoin => 1 << 2,
        PlayerLeave => 1 << 3,
        Chat => 1 << 4,
        PlayerMove => 1 << 5,
        PlayerInteract => 1 << 6,
        BlockBreak => 1 << 7,
        BlockPlace => 1 << 8,
        PlayerAttack => 1 << 9,
        EntityDamage => 1 << 10,
        EntityDeath => 1 << 11,
        PlayerCommand => 1 << 12,
        ContainerClick => 1 << 13,
        ItemDrop => 1 << 14,
        ItemPickup => 1 << 15,
        PlayerRespawn => 1 << 16,
    };
}

fn event_name(k: EventKind) -> const u8[:] {
    return match k {
        ServerStart => "server.start",
        ServerStop => "server.stop",
        PlayerJoin => "player.join",
        PlayerLeave => "player.leave",
        Chat => "player.chat",
        PlayerMove => "player.move",
        PlayerInteract => "player.interact",
        BlockBreak => "block.break",
        BlockPlace => "block.place",
        PlayerAttack => "player.attack",
        EntityDamage => "entity.damage",
        EntityDeath => "entity.death",
        PlayerCommand => "player.command",
        ContainerClick => "container.click",
        ItemDrop => "item.drop",
        ItemPickup => "item.pickup",
        PlayerRespawn => "player.respawn",
    };
}

fn is_cancellable(k: EventKind) -> bool {
    return match k {
        ServerStart => false,
        ServerStop => false,
        EntityDeath => false,
        PlayerRespawn => false,
        _ => true,
    };
}

struct Event {
    kind:      EventKind,
    actor:     u8[..32]  = "",
    target:    u8[..32]  = "",
    message:   u8[..128] = "",
    x:         i32       = 0,
    y:         i32       = 0,
    z:         i32       = 0,
    block_id:  u16       = 0,
    item_id:   u16       = 0,
    slot:      i32       = 0,
    damage:    f32       = 0.0,
    cancelled: bool      = false,
}

enum HostActionKind {
    Broadcast,
    Kick,
    SetBlock,
    RunCommand,
}

struct HostAction {
    kind:     HostActionKind,
    target:   u8[..32]  = "",
    text:     u8[..128] = "",
    x:        i32       = 0,
    y:        i32       = 0,
    z:        i32       = 0,
    block_id: u16       = 0,
}

struct PluginInfo {
    name:               u8[..32],
    version:            u8[..16],
    enabled:            bool = true,
    cancel_block_break: bool = false,
    subscribed_mask:    u32  = 0x1FFFF, // all 17 events by default
    cancel_mask:        u32  = 0,
    events_seen:        i64  = 0,
}

root struct Bus {
    plugins:           PluginInfo[>..]  = [],
    host_actions:      HostAction[>..<] = [],
    events_dispatched: i64              = 0,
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

fn set_cancel_rule(bus: Bus&, plugin_idx: i64, kind: EventKind, cancel: bool) {
    if plugin_idx < 0 || plugin_idx >= bus.plugins.len { return; }
    let bit = event_bit(kind);
    if cancel {
        bus.plugins[plugin_idx].cancel_mask = bus.plugins[plugin_idx].cancel_mask | bit;
    } else {
        bus.plugins[plugin_idx].cancel_mask = bus.plugins[plugin_idx].cancel_mask & (~bit);
    }
}

fn host_broadcast(bus: Bus&, text: const u8[:]) {
    var act = HostAction { kind: HostActionKind.Broadcast };
    let n = if text.len < 128 { text.len } else { 128 };
    for i in n { act.text.push(text[i]); }
    bus.host_actions.push(act);
}

fn host_kick(bus: Bus&, player_name: const u8[:], reason: const u8[:]) {
    var act = HostAction { kind: HostActionKind.Kick };
    let nt = if player_name.len < 32 { player_name.len } else { 32 };
    for i in nt { act.target.push(player_name[i]); }
    let nr = if reason.len < 128 { reason.len } else { 128 };
    for i in nr { act.text.push(reason[i]); }
    bus.host_actions.push(act);
}

fn host_set_block(bus: Bus&, x: i32, y: i32, z: i32, block_id: u16) {
    bus.host_actions.push(HostAction {
        kind:     HostActionKind.SetBlock,
        x:        x,
        y:        y,
        z:        z,
        block_id: block_id,
    });
}

fn drain_host_actions(bus: Bus&, out: HostAction[>..]&) {
    for a in bus.host_actions { out.push(a); }
    bus.host_actions.clear();
}

fn dispatch(bus: Bus&, ev: Event&) -> bool {
    bus.events_dispatched++;
    let bit = event_bit(ev.kind);
    let can_cancel = is_cancellable(ev.kind);
    for &p in bus.plugins {
        if !p.enabled { continue; }
        if (p.subscribed_mask & bit) != 0 {
            p.events_seen++;
        }
        if can_cancel {
            if (p.cancel_mask & bit) != 0 {
                ev.cancelled = true;
            }
            match ev.kind {
                BlockBreak => {
                    if p.cancel_block_break { ev.cancelled = true; }
                },
                _ => {},
            }
        }
        if ev.cancelled { return false; }
    }
    return !ev.cancelled;
}

// Global runtime event bus shared across Java, Bedrock, and server tick handlers.
var g_bus = Bus {};

fn copy_actor(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy_msg(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

fn emit_actor(kind: EventKind, actor: const u8[:]) -> bool {
    var ev = Event { kind: kind };
    copy_actor(ev.actor, actor);
    return dispatch(g_bus, ev);
}

fn emit_message(kind: EventKind, actor: const u8[:], message: const u8[:]) -> bool {
    var ev = Event { kind: kind };
    copy_actor(ev.actor, actor);
    copy_msg(ev.message, message);
    return dispatch(g_bus, ev);
}

fn emit_block(kind: EventKind, actor: const u8[:], x: i32, y: i32, z: i32, block_id: u16) -> bool {
    var ev = Event {
        kind:     kind,
        x:        x,
        y:        y,
        z:        z,
        block_id: block_id,
    };
    copy_actor(ev.actor, actor);
    return dispatch(g_bus, ev);
}

fn emit_attack(actor: const u8[:], target: const u8[:], damage: f32) -> bool {
    var ev = Event {
        kind:   EventKind.PlayerAttack,
        damage: damage,
    };
    copy_actor(ev.actor, actor);
    copy_actor(ev.target, target);
    return dispatch(g_bus, ev);
}
