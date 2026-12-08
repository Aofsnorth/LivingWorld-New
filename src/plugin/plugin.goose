// Event-driven cancellable plugin bus (100% edition-agnostic) with all 17 Go
// LivingWorld event types, per-event handler subscriptions, Host capability API,
// and facade re-exports for M2 extension core modules (`types`, `manifest`,
// `resolver`, `lifecycle`, `registry`, `scheduler`, `security`), Wave 4
// M5-M8 adapters (`nukkit_compat`, `pmmp_compat`, `bedrock_hosts_compat`,
// `fabric_quilt_compat`, `forge_neoforge_compat`, `cross_edition`, `coexistence`),
// and Wave 6/8/10 runtime modules (`persistence`, `telemetry`, `sponge_folia_compat`,
// `discovery`, `event_bus`, `reload_manager`, `resource_pack_host`).
namespace plugin;

import std;
import plugin.types;
import plugin.manifest;
import plugin.resolver;
import plugin.lifecycle;
import plugin.registry;
import plugin.scheduler;
import plugin.security;
import plugin.nukkit_compat;
import plugin.pmmp_compat;
import plugin.bedrock_hosts_compat;
import plugin.fabric_quilt_compat;
import plugin.forge_neoforge_compat;
import plugin.cross_edition;
import plugin.coexistence;
import plugin.persistence;
import plugin.telemetry;
import plugin.sponge_folia_compat;
import plugin.discovery;
import plugin.event_bus;
import plugin.reload_manager;
import plugin.resource_pack_host;
import plugin.bridge;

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
    dim:      i32       = 0,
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

const MAX_BUS_PLUGINS:      i64 = 64;
const MAX_BUS_HOST_ACTIONS: i64 = 256;

root struct Bus {
    plugins:           PluginInfo[>..]  = [],
    host_actions:      HostAction[>..<] = [],
    events_dispatched: i64              = 0,
}

fn register(bus: Bus&, name: const u8[:], ver: const u8[:]) {
    if name.len == 0 || bus.plugins.len >= MAX_BUS_PLUGINS { return; }
    var p = PluginInfo { name: "", version: "", enabled: true };
    let nn = utf8_safe_prefix_len(name, 32);
    for i in nn { p.name.push(name[i]); }
    let nv = utf8_safe_prefix_len(ver, 16);
    for i in nv { p.version.push(ver[i]); }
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
    if bus.host_actions.len >= MAX_BUS_HOST_ACTIONS { return; }
    var act = HostAction { kind: HostActionKind.Broadcast };
    let n = utf8_safe_prefix_len(text, 128);
    for i in n { act.text.push(text[i]); }
    bus.host_actions.push(act);
}

fn host_kick(bus: Bus&, player_name: const u8[:], reason: const u8[:]) {
    if bus.host_actions.len >= MAX_BUS_HOST_ACTIONS { return; }
    var act = HostAction { kind: HostActionKind.Kick };
    let nt = utf8_safe_prefix_len(player_name, 32);
    for i in nt { act.target.push(player_name[i]); }
    let nr = utf8_safe_prefix_len(reason, 128);
    for i in nr { act.text.push(reason[i]); }
    bus.host_actions.push(act);
}

fn host_set_block(bus: Bus&, x: i32, y: i32, z: i32, block_id: u16) {
    host_set_block_dim(bus, 0, x, y, z, block_id);
}

fn host_set_block_dim(bus: Bus&, dim: i32, x: i32, y: i32, z: i32, block_id: u16) {
    if bus.host_actions.len >= MAX_BUS_HOST_ACTIONS { return; }
    bus.host_actions.push(HostAction {
        kind:     HostActionKind.SetBlock,
        x:        x,
        y:        y,
        z:        z,
        block_id: block_id,
        dim:      dim,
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
        if (p.subscribed_mask & bit) == 0 { continue; }
        p.events_seen++;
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
    let n = utf8_safe_prefix_len(src, 32);
    for i in n { dst.push(src[i]); }
}

fn copy_msg(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = utf8_safe_prefix_len(src, 128);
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
    if !dispatch(g_bus, ev) { return false; }
    if kind == EventKind.Chat && !bridge_dispatch_chat_event(actor, message) {
        return false;
    }
    return true;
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

// ==================== Wave 4 (M5-M8) Ecosystem Adapter Facade ====================

struct Wave4AdapterSummary {
    adapter_count:          u8  = 7,
    cross_edition_mappings: i32 = 0,
    coexistence_subs:       u16 = 0,
    coexistence_routes:     u16 = 0,
    coexistence_collisions: u32 = 0,
}

fn facade_nukkit_manifest(text: const u8[:], out: ExtensionManifest&) -> bool {
    var meta = NukkitPluginMeta {};
    if !parse_nukkit_plugin_yml(text, meta) { return false; }
    return nukkit_meta_to_manifest(meta, out);
}

fn facade_pmmp_manifest(text: const u8[:], out: ExtensionManifest&) -> bool {
    var meta = PmmpPluginMeta {};
    if !parse_pmmp_plugin_yml(text, meta) { return false; }
    return pmmp_meta_to_manifest(meta, out);
}

fn facade_endstone_manifest(text: const u8[:], out: ExtensionManifest&) -> bool {
    var meta = EndstonePluginMeta {};
    if !parse_endstone_pyproject(text, meta) { return false; }
    return endstone_meta_to_manifest(meta, out);
}

fn facade_dragonfly_manifest(meta: DragonflyModuleMeta&, out: ExtensionManifest&) -> bool {
    return dragonfly_meta_to_manifest(meta, out);
}

fn facade_levilamina_manifest(
    json_text:  const u8[:],
    out:        ExtensionManifest&,
    reason_out: u8[..128]&,
) -> bool {
    var meta = LeviLaminaMeta {};
    if !parse_levilamina_manifest(json_text, meta) {
        copy_ext_128(reason_out, "rejected: malformed LeviLamina manifest");
        return false;
    }
    return levilamina_meta_to_manifest(meta, out, reason_out);
}

fn facade_fabric_quilt_manifest(
    json_text: const u8[:],
    out:       ExtensionManifest&,
    tier_out:  u8&,
) -> bool {
    var meta = FabricModMeta {};
    tier_out = FABRIC_TIER_UNSUPPORTED;
    if !parse_fabric_mod_json(json_text, meta) { return false; }
    tier_out = fabric_classify_compat_tier(meta);
    return fabric_meta_to_manifest(meta, out);
}

fn facade_forge_neoforge_manifest(
    toml_text:   const u8[:],
    is_neoforge: bool,
    out:         ExtensionManifest&,
    tier_out:    u8&,
) -> bool {
    var meta = ForgeModMeta {};
    tier_out = FORGE_TIER_UNSUPPORTED;
    if !parse_mods_toml(toml_text, is_neoforge, meta) { return false; }
    tier_out = forge_classify_compat_tier(meta);
    return forge_meta_to_manifest(meta, out);
}

fn facade_negotiate_edition_caps(edition: u8, has_rp: bool, has_bp: bool) -> u32 {
    return negotiate_client_caps(edition, has_rp, has_bp);
}

fn facade_cross_edition_active_count(tr: CrossEditionTranslator&) -> i32 {
    var count: i32 = 0;
    for i in tr.mappings.len {
        if tr.mappings[i].active { count++; }
    }
    return count;
}

fn facade_wave4_summary(
    tr:  CrossEditionTranslator&,
    arb: CoexistenceArbiter&,
) -> Wave4AdapterSummary {
    return Wave4AdapterSummary {
        adapter_count:          7,
        cross_edition_mappings: facade_cross_edition_active_count(tr),
        coexistence_subs:       arb.sub_count,
        coexistence_routes:     arb.route_count,
        coexistence_collisions: arb.collision_count,
    };
}

// ==================== Wave 6, 8 & 10 Runtime Module Facade ====================

struct PluginFacadeCatalog {
    module_count:         u8  = 21,
    kv_schema_version:    u16 = PERSIST_SCHEMA_VERSION,
    kv_active_entries:    u16 = 0,
    telemetry_budget_us:  u64 = TELEMETRY_TICK_BUDGET_US,
    telemetry_overruns:   u64 = 0,
    folia_executed_tasks: u64 = 0,
}

fn facade_module_catalog() -> PluginFacadeCatalog {
    return PluginFacadeCatalog {};
}

fn facade_sponge_manifest(json_text: const u8[:], out: SpongePluginMeta&) -> bool {
    return parse_sponge_plugins_json(json_text, out);
}

fn facade_runtime_health(
    kv:    ExtKvStore&,
    tel:   ExtensionTelemetryStore&,
    folia: FoliaRegionScheduler&,
) -> PluginFacadeCatalog {
    return PluginFacadeCatalog {
        module_count:         21,
        kv_schema_version:    kv.schema_version,
        kv_active_entries:    kv.active_count,
        telemetry_budget_us:  tel.tick_budget_us,
        telemetry_overruns:   tel.total_overruns,
        folia_executed_tasks: folia.total_executed,
    };
}

fn facade_detect_provider(filename: const u8[:]) -> u8 {
    return discovery_detect_provider(filename);
}

fn facade_discover_extension(
    t:           DiscoveryTable&,
    id:          const u8[:],
    path:        const u8[:],
    filename:    const u8[:],
    server_mode: const u8[:],
) -> i32 {
    return discovery_register(t, id, path, filename, server_mode);
}

fn facade_event_bus_register(
    bus:              EventBus&,
    ext_id:           const u8[:],
    event_kind:       u16,
    priority:         u8,
    ignore_cancelled: bool,
) -> i32 {
    return event_bus_register(bus, ext_id, event_kind, priority, ignore_cancelled);
}

fn facade_reload_phase(tx: const ReloadTransaction&) -> const u8[:] {
    return reload_phase_name(tx.phase);
}

fn facade_hosted_pack_count(cat: const ResourcePackCatalog&) -> i32 {
    var count: i32 = 0;
    for i in cat.packs.len {
        if cat.packs[i].active { count++; }
    }
    return count;
}
