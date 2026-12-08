// Admin `/extensions` inspection output formatters (summary, detail, providers, metrics).
//
// Public invariants:
// - Pure read-only formatters: never mutate `ExtensionManager`, `ExtensionTelemetryStore`, or `Config`.
// - `format_extension_detail` bounds-checks `idx` and returns `false` with a safe message on invalid index.
namespace command;

import std;
import core.config;
import gameplay.permission;
import plugin.types;
import plugin.lifecycle;
import plugin.telemetry;
import command.parser.parser;

var g_ext_mgr = plugin::ExtensionManager {};
var g_ext_cfg = config::Config {};
var g_ext_telemetry = plugin::ExtensionTelemetryStore {};

fn sync_extension_command_state(mgr: plugin::ExtensionManager&, cfg: config::Config&) {
    g_ext_mgr = mgr;
    g_ext_cfg = cfg;
}

fn sync_extension_telemetry(store: plugin::ExtensionTelemetryStore&) {
    g_ext_telemetry = store;
}

fn ext_server_mode_name(mode: u8) -> const u8[:] {
    if mode == config::SERVER_MODE_CROSSPLAY { return "crossplay"; }
    if mode == config::SERVER_MODE_JAVA { return "java"; }
    if mode == config::SERVER_MODE_BEDROCK { return "bedrock"; }
    return "invalid";
}

fn append_csv_token(out_buf: u8[>..]&, count: i64&, label: const u8[:]) {
    if count > 0 { out_buf.append(", "); }
    out_buf.append(label);
    count++;
}

fn format_enabled_providers(p: config::ExtensionsProvidersConfig, out_buf: u8[>..]&) {
    var count: i64 = 0;
    if p.native_enabled { append_csv_token(out_buf, count, "native"); }
    if p.bukkit_enabled { append_csv_token(out_buf, count, "bukkit"); }
    if p.fabric_enabled { append_csv_token(out_buf, count, "fabric"); }
    if p.forge_enabled { append_csv_token(out_buf, count, "forge"); }
    if p.nukkit_enabled { append_csv_token(out_buf, count, "nukkit"); }
    if p.pocketmine_enabled { append_csv_token(out_buf, count, "pocketmine"); }
    if p.dragonfly_enabled { append_csv_token(out_buf, count, "dragonfly"); }
    if p.endstone_enabled { append_csv_token(out_buf, count, "endstone"); }
    if p.levilamina_enabled { append_csv_token(out_buf, count, "levilamina"); }
    if p.bedrock_addons_enabled { append_csv_token(out_buf, count, "bedrock_addon"); }
    if p.java_data_packs_enabled { append_csv_token(out_buf, count, "java_datapack"); }
    if count == 0 { out_buf.append("none"); }
}

fn format_capability_flags(mask: u32, out_buf: u8[>..]&) {
    var count: i64 = 0;
    if plugin::has_capability(mask, plugin::CAP_COMMANDS) { append_csv_token(out_buf, count, "commands"); }
    if plugin::has_capability(mask, plugin::CAP_EVENTS) { append_csv_token(out_buf, count, "events"); }
    if plugin::has_capability(mask, plugin::CAP_WORLD_READ) { append_csv_token(out_buf, count, "world_read"); }
    if plugin::has_capability(mask, plugin::CAP_WORLD_WRITE) { append_csv_token(out_buf, count, "world_write"); }
    if plugin::has_capability(mask, plugin::CAP_ENTITIES) { append_csv_token(out_buf, count, "entities"); }
    if plugin::has_capability(mask, plugin::CAP_INVENTORY) { append_csv_token(out_buf, count, "inventory"); }
    if plugin::has_capability(mask, plugin::CAP_PACKETS) { append_csv_token(out_buf, count, "packets"); }
    if plugin::has_capability(mask, plugin::CAP_CUSTOM_CONTENT) { append_csv_token(out_buf, count, "custom_content"); }
    if plugin::has_capability(mask, plugin::CAP_FILESYSTEM) { append_csv_token(out_buf, count, "filesystem"); }
    if plugin::has_capability(mask, plugin::CAP_NETWORK) { append_csv_token(out_buf, count, "network"); }
    if plugin::has_capability(mask, plugin::CAP_SCHEDULER) { append_csv_token(out_buf, count, "scheduler"); }
    if count == 0 { out_buf.append("none"); }
}

// Formats the `/extensions` admin summary: active serverMode, extensions.enabled,
// enabled provider list, and extension counts grouped by lifecycle state.
fn format_extensions_summary(
    mgr:     plugin::ExtensionManager&,
    cfg:     config::Config&,
    out_buf: u8[>..]&,
) {
    out_buf.clear();

    var n_discovered: i64 = 0;
    var n_validated:  i64 = 0;
    var n_resolved:   i64 = 0;
    var n_loaded:     i64 = 0;
    var n_enabled:    i64 = 0;
    var n_disabled:   i64 = 0;
    var n_failed:     i64 = 0;
    var n_unloaded:   i64 = 0;

    for i in mgr.records.len {
        let st = mgr.records[i].state;
        if st == plugin::EXT_STATE_DISCOVERED { n_discovered++; }
        else if st == plugin::EXT_STATE_VALIDATED { n_validated++; }
        else if st == plugin::EXT_STATE_RESOLVED { n_resolved++; }
        else if st == plugin::EXT_STATE_LOADED { n_loaded++; }
        else if st == plugin::EXT_STATE_ENABLED { n_enabled++; }
        else if st == plugin::EXT_STATE_DISABLED { n_disabled++; }
        else if st == plugin::EXT_STATE_FAILED { n_failed++; }
        else if st == plugin::EXT_STATE_UNLOADED { n_unloaded++; }
    }

    let enabled_str: const u8[:] = if cfg.extensions.enabled { "true" } else { "false" };
    format(
        out_buf,
        "Extensions: serverMode=",
        ext_server_mode_name(cfg.server_mode),
        ", enabled=",
        enabled_str,
        ", providers=[",
    );
    format_enabled_providers(cfg.extensions.providers, out_buf);
    format(
        out_buf,
        "], total=",
        mgr.records.len,
        " (discovered=",
        n_discovered,
        ", validated=",
        n_validated,
        ", resolved=",
        n_resolved,
        ", loaded=",
        n_loaded,
        ", enabled=",
        n_enabled,
        ", disabled=",
        n_disabled,
        ", failed=",
        n_failed,
        ", unloaded=",
        n_unloaded,
        ")",
    );
}

// Formats detailed inspection output for a single registered extension record.
fn format_extension_detail(
    mgr:     plugin::ExtensionManager&,
    idx:     i64,
    out_buf: u8[>..]&,
) -> bool {
    out_buf.clear();
    if idx < 0 || idx >= mgr.records.len {
        out_buf.append("Extension not found");
        return false;
    }

    let rec .= mgr.records[idx];
    format(
        out_buf,
        "Extension ",
        rec.manifest.id,
        " v",
        rec.manifest.version,
        " [provider=",
        plugin::provider_name(rec.manifest.provider),
        ", state=",
        plugin::ext_state_name(rec.state),
        ", capabilities=[",
    );
    format_capability_flags(rec.manifest.capabilities, out_buf);
    format(out_buf, "], granted=[");
    format_capability_flags(rec.granted_caps, out_buf);
    format(
        out_buf,
        "], fault_count=",
        rec.fault_count,
        "/",
        mgr.fault_threshold,
    );
    if rec.last_error.len > 0 {
        format(out_buf, ", last_error=\"", rec.last_error, "\"");
    }
    out_buf.append("]");
    return true;
}

// Formats a concise list of all registered extensions (`id@version [provider, state]`).
fn format_extensions_list(mgr: plugin::ExtensionManager&, out_buf: u8[>..]&) {
    out_buf.clear();
    if mgr.records.len == 0 {
        out_buf.append("Extensions (0): none");
        return;
    }
    format(out_buf, "Extensions (", mgr.records.len, "): ");
    for i in mgr.records.len {
        if i > 0 { out_buf.append(", "); }
        let rec .= mgr.records[i];
        format(
            out_buf,
            rec.manifest.id,
            "@",
            rec.manifest.version,
            " [",
            plugin::provider_name(rec.manifest.provider),
            ", ",
            plugin::ext_state_name(rec.state),
            "]",
        );
    }
}

// Formats enabled extension providers and serverMode policy.
fn format_extensions_providers(cfg: config::Config&, out_buf: u8[>..]&) {
    out_buf.clear();
    let enabled_str: const u8[:] = if cfg.extensions.enabled { "true" } else { "false" };
    format(
        out_buf,
        "Extension providers (enabled=",
        enabled_str,
        ", serverMode=",
        ext_server_mode_name(cfg.server_mode),
        "): ",
    );
    format_enabled_providers(cfg.extensions.providers, out_buf);
}

// Formats `/extensions metrics` / `/extensions stats` using `plugin/telemetry.goose`
// (offender count, IPC drops, circuit-breaker trips, and formatted summary).
fn format_extensions_metrics(store: plugin::ExtensionTelemetryStore&, out_buf: u8[>..]&) {
    out_buf.clear();
    let offenders = plugin::telemetry_count_offenders(store);
    format(
        out_buf,
        "Extension metrics: offenders=",
        offenders,
        ", ipc_drops=",
        store.total_ipc_drops,
        ", cb_trips=",
        store.total_cb_trips,
    );
    var summary: u8[..1024] = "";
    if plugin::telemetry_format_summary(store, summary) && summary.len > 0 {
        out_buf.append(" | ");
        out_buf.append(summary);
    }
}

// Dispatches `/extensions` (alias `/ext`) with subcommands `list`, `info <id>`,
// `providers`, `metrics`/`stats`, and `status` (default when no subcommand is given).
fn dispatch_extensions(
    cmd:        const u8[:],
    args:       ArgList&,
    nargs:      i64,
    sender:     const u8[:],
    is_console: bool,
    perms:      permission::Engine&,
    res:        CommandResult&,
) -> bool {
    if cmd != "extensions" { return false; }
    if !check_perm_level(sender, is_console, perms, "extensions", permission::OP_LEVEL_ADMIN, false) {
        res = deny(res, "extensions");
        return true;
    }

    var buf: u8[>..] = [];
    if nargs <= 0 || args.tokens.len < 2 {
        format_extensions_summary(g_ext_mgr, g_ext_cfg, buf);
        set_out(res, buf);
        return true;
    }

    let sub = lower_copy32(args.tokens[1]);
    if sub == "status" {
        format_extensions_summary(g_ext_mgr, g_ext_cfg, buf);
        set_out(res, buf);
        return true;
    }
    if sub == "list" {
        format_extensions_list(g_ext_mgr, buf);
        set_out(res, buf);
        return true;
    }
    if sub == "providers" {
        format_extensions_providers(g_ext_cfg, buf);
        set_out(res, buf);
        return true;
    }
    if sub == "metrics" || sub == "stats" {
        format_extensions_metrics(g_ext_telemetry, buf);
        set_out(res, buf);
        return true;
    }
    if sub == "info" {
        if nargs < 2 || args.tokens.len < 3 {
            return fail_cmd(res, "Usage: /extensions info <id>");
        }
        let idx = plugin::find_extension(g_ext_mgr, args.tokens[2]);
        let ok = format_extension_detail(g_ext_mgr, idx, buf);
        res.ok = ok;
        set_out(res, buf);
        return true;
    }
    return fail_cmd(res, "Usage: /extensions [list | info <id> | providers | status | metrics | stats]");
}
