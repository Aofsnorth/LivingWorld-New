// Environment variable overrides, ops.txt merging, and config file loader.
//
// Public invariants:
// - Precedence order: `default_config()` -> YAML file -> sibling `ops.txt` merge -> `LIVINGWORLD_*`
//   (falling back to `LW_*`) environment overrides; empty env values are ignored.
// - `load_or_create_file` atomically writes default YAML only when the config file cannot be read.
// - `ensure_parent_dir` skips bare Windows drive roots (`X:`).
namespace config;

import std;
import os;
import core.config.types;
import core.config.parser;

fn read_env_pair(primary: const u8[:], fallback_name: const u8[:], out: u8[>..]&) -> bool {
    if env(primary, out) && out.len > 0 { return true; }
    out.clear();
    if env(fallback_name, out) && out.len > 0 { return true; }
    return false;
}

// Apply a single LIVINGWORLD_* or LW_* environment variable override to cfg.
fn apply_env_kv(cfg: Config&, key: const u8[:], val: const u8[:]) -> bool {
    if val.len == 0 { return false; }
    if key == "LIVINGWORLD_SERVER_NAME" || key == "LW_SERVER_NAME" {
        copy_limited64(cfg.server_name, val);
        return true;
    }
    if key == "LIVINGWORLD_PLUGINS_DIR" || key == "LW_PLUGINS_DIR" {
        copy_limited128(cfg.plugins_dir, val);
        return true;
    }
    if key == "LIVINGWORLD_JAVA_PORT" || key == "LW_JAVA_PORT" {
        cfg.java.port = parse_i64(val, cfg.java.port) as i32;
        return true;
    }
    if key == "LIVINGWORLD_BEDROCK_PORT" || key == "LW_BEDROCK_PORT" {
        cfg.bedrock.port = parse_i64(val, cfg.bedrock.port) as i32;
        return true;
    }
    if key == "LIVINGWORLD_DEFAULT_GAMEMODE" || key == "LW_DEFAULT_GAMEMODE" {
        cfg.default_gamemode = parse_i64(val, cfg.default_gamemode) as i32;
        return true;
    }
    if key == "LIVINGWORLD_DIFFICULTY" || key == "LW_DIFFICULTY" {
        copy_limited(cfg.world.difficulty, val);
        return true;
    }
    if key == "LIVINGWORLD_ONLINE_MODE" || key == "LW_ONLINE_MODE" {
        cfg.java.online_mode = parse_bool(val, cfg.java.online_mode);
        return true;
    }
    if key == "LIVINGWORLD_SKIN_MODE" || key == "LW_SKIN_MODE" {
        copy_limited(cfg.java.skin_source, val);
        return true;
    }
    if key == "LIVINGWORLD_SPAWN_MODE" || key == "LW_SPAWN_MODE" {
        if eq_ignore_case(val, "bedrock") { copy_limited(cfg.world.spawn_mode, "bedrock"); }
        else { copy_limited(cfg.world.spawn_mode, "java"); }
        return true;
    }
    if key == "LIVINGWORLD_MINESKIN_API_KEY" || key == "LW_MINESKIN_API_KEY" {
        copy_limited128(cfg.java.mineskin_api_key, val);
        return true;
    }
    if key == "LIVINGWORLD_MECHANICS_MODE" || key == "LW_MECHANICS_MODE" {
        if eq_ignore_case(val, "bedrock") { copy_limited(cfg.mechanics_mode, "bedrock"); }
        else { copy_limited(cfg.mechanics_mode, "java"); }
        return true;
    }
    if key == "LIVINGWORLD_SERVER_MODE" || key == "LW_SERVER_MODE" {
        cfg.server_mode = parse_server_mode(val);
        return true;
    }
    if key == "LIVINGWORLD_EXTENSIONS_ENABLED" || key == "LW_EXTENSIONS_ENABLED" {
        cfg.extensions.enabled = parse_bool(val, cfg.extensions.enabled);
        return true;
    }
    return false;
}

// Apply both LIVINGWORLD_* (1:1 Go parity) and LW_* environment variable overrides.
fn apply_env_overrides(cfg: Config&) {
    var b1: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_SERVER_NAME", "LW_SERVER_NAME", b1) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_SERVER_NAME", b1);
    }
    var b2: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_PLUGINS_DIR", "LW_PLUGINS_DIR", b2) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_PLUGINS_DIR", b2);
    }
    var b3: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_JAVA_PORT", "LW_JAVA_PORT", b3) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_JAVA_PORT", b3);
    }
    var b4: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_BEDROCK_PORT", "LW_BEDROCK_PORT", b4) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_BEDROCK_PORT", b4);
    }
    var b5: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_DEFAULT_GAMEMODE", "LW_DEFAULT_GAMEMODE", b5) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_DEFAULT_GAMEMODE", b5);
    }
    var b6: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_DIFFICULTY", "LW_DIFFICULTY", b6) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_DIFFICULTY", b6);
    }
    var b7: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_ONLINE_MODE", "LW_ONLINE_MODE", b7) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_ONLINE_MODE", b7);
    }
    var b8: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_SKIN_MODE", "LW_SKIN_MODE", b8) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_SKIN_MODE", b8);
    }
    var b9: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_SPAWN_MODE", "LW_SPAWN_MODE", b9) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_SPAWN_MODE", b9);
    }
    var b10: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_MINESKIN_API_KEY", "LW_MINESKIN_API_KEY", b10) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_MINESKIN_API_KEY", b10);
    }
    var b11: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_MECHANICS_MODE", "LW_MECHANICS_MODE", b11) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_MECHANICS_MODE", b11);
    }
    var b12: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_SERVER_MODE", "LW_SERVER_MODE", b12) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_SERVER_MODE", b12);
    }
    var b13: u8[>..] = [];
    if read_env_pair("LIVINGWORLD_EXTENSIONS_ENABLED", "LW_EXTENSIONS_ENABLED", b13) {
        let _ = apply_env_kv(cfg, "LIVINGWORLD_EXTENSIONS_ENABLED", b13);
    }
}

fn derive_ops_path(config_path: const u8[:], out: u8[>..]&) {
    // Match Go strings.Replace(path, "config.yml", "ops.txt", 1), or sibling ops.txt.
    let needle = "config.yml";
    if config_path.len >= needle.len {
        var i: i64 = 0;
        while i + needle.len <= config_path.len {
            if config_path[i..i + needle.len] == needle {
                out.append(config_path[..i]);
                out.append("ops.txt");
                out.append(config_path[i + needle.len..]);
                return;
            }
            i++;
        }
    }
    var last_sep: i64 = -1;
    for i in config_path.len {
        if config_path[i] == '/' || config_path[i] == '\\' { last_sep = i; }
    }
    if last_sep >= 0 {
        out.append(config_path[..last_sep + 1]);
    }
    out.append("ops.txt");
}

fn merge_ops_file(cfg: Config&, ops_path: const u8[:]) -> bool {
    var raw: u8[>..] = [];
    if !read_file(ops_path, raw) { return false; }
    var pos: i64 = 0;
    while pos < raw.len {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end++; }
        let line = trim_ws(strip_comment(raw[pos..end]));
        if line.len > 0 { add_op(cfg, line); }
        pos = end + 1;
    }
    return true;
}

fn ensure_parent_dir(path: const u8[:]) {
    var i: i64 = 0;
    while i < path.len {
        if path[i] == '/' || path[i] == '\\' {
            if i > 0 {
                // Avoid trying to mkdir a Windows drive root like "C:"
                if !(i == 2 && path[1] == ':') {
                    let _ = make_dir(path[..i]);
                }
            }
        }
        i++;
    }
}

fn default_yaml(out: u8[>..]&) {
    out.append("# LivingWorld (Goose Edition) Server Configuration\n");
    out.append("# Auto-generated default configuration.\n\n");
    out.append("serverName: LivingWorld Server\n");
    out.append("motd: LivingWorld Server\n");
    out.append("serverMode: crossplay # crossplay | java | bedrock\n");
    out.append("pluginsDir: \"\"\n\n");
    out.append("# Default gamemode for first-time players: 0=survival, 1=creative, 2=adventure, 3=spectator\n");
    out.append("defaultGamemode: 0\n\n");
    out.append("# Server-wide combat & gameplay mechanics mode: java (default) | bedrock\n");
    out.append("mechanics:\n");
    out.append("  mode: java # java | bedrock\n\n");
    out.append("# Operators / admins (also mirrored to ops.txt)\n");
    out.append("ops: []\n\n");
    out.append("world:\n");
    out.append("  type: overworld # superflat | overworld\n");
    out.append("  seed: # leave blank or 0 for a random seed on first world creation\n");
    out.append("  spawn:\n");
    out.append("    x: 0\n");
    out.append("    y: 4 # overworld: auto-snapped to terrain surface on startup\n");
    out.append("    z: 0\n");
    out.append("    yaw: 0\n");
    out.append("    pitch: 0\n");
    out.append("  persistence: true\n");
    out.append("  directory: worlds\n");
    out.append("  autosaveSeconds: 300\n");
    out.append("  difficulty: normal # peaceful | easy | normal | hard\n");
    out.append("  spawnMobs: true\n");
    out.append("  spawnMode: java # java | bedrock\n");
    out.append("  dayNightCycle: true\n");
    out.append("  alwaysDay: false\n");
    out.append("  weatherCycle: true\n");
    out.append("  locatorBar: true\n");
    out.append("  weatherDurations:\n");
    out.append("    clearMinSeconds: 600\n");
    out.append("    clearMaxSeconds: 1800\n");
    out.append("    rainMinSeconds: 180\n");
    out.append("    rainMaxSeconds: 420\n");
    out.append("    thunderMinSeconds: 120\n");
    out.append("    thunderMaxSeconds: 300\n\n");
    out.append("java:\n");
    out.append("  bind: 0.0.0.0\n");
    out.append("  port: 25565\n");
    out.append("  onlineMode: false\n");
    out.append("  maxPlayers: 20\n");
    out.append("  viewDistance: 10\n");
    out.append("  simulationDistance: 10\n");
    out.append("  mineSkinAPIKey: \"\"\n");
    out.append("  skinSource: auto # auto | mojang | ely | none\n");
    out.append("  bedrockHDSkins: true\n\n");
    out.append("bedrock:\n");
    out.append("  bind: 0.0.0.0\n");
    out.append("  port: 19132\n");
    out.append("  authDisabled: true\n");
    out.append("  maxPlayers: 20\n");
    out.append("  viewDistance: 10\n\n");
    out.append("# Extension & plugin providers (all default-off; enable selectively)\n");
    out.append("extensions:\n");
    out.append("  enabled: false\n");
    out.append("  autoDiscover: true\n");
    out.append("  directory: \"extensions\"\n");
    out.append("  providers:\n");
    out.append("    native:\n");
    out.append("      enabled: false\n");
    out.append("    bukkit:\n");
    out.append("      enabled: false\n");
    out.append("    fabric:\n");
    out.append("      enabled: false\n");
    out.append("    forge:\n");
    out.append("      enabled: false\n");
    out.append("    nukkit:\n");
    out.append("      enabled: false\n");
    out.append("    pocketmine:\n");
    out.append("      enabled: false\n");
    out.append("    dragonfly:\n");
    out.append("      enabled: false\n");
    out.append("    endstone:\n");
    out.append("      enabled: false\n");
    out.append("    levilamina:\n");
    out.append("      enabled: false\n");
    out.append("    bedrockAddons:\n");
    out.append("      enabled: false\n");
    out.append("    javaDataPacks:\n");
    out.append("      enabled: false\n");
}

fn write_default_file(path: const u8[:]) -> bool {
    ensure_parent_dir(path);
    var yaml: u8[>..] = [];
    default_yaml(yaml);
    return write_file_atomic(path, yaml);
}

fn load_file(path: const u8[:]) -> Config, bool {
    var content: u8[>..] = [];
    if !read_file(path, content) {
        var def_cfg = default_config();
        var ops_path: u8[>..] = [];
        derive_ops_path(path, ops_path);
        let _ = merge_ops_file(def_cfg, ops_path);
        apply_env_overrides(def_cfg);
        return def_cfg, false;
    }
    var cfg = parse_yaml(content);
    var ops_path: u8[>..] = [];
    derive_ops_path(path, ops_path);
    let _ = merge_ops_file(cfg, ops_path);
    return cfg, true;
}

// Loads config from path; if missing, auto-creates a default YAML file (and parent dirs) first.
// Returns (config, loaded_from_disk, created_new_file).
fn load_or_create_file(path: const u8[:]) -> Config, bool, bool {
    let cfg, ok = load_file(path);
    if ok {
        return cfg, true, false;
    }
    if write_default_file(path) {
        let created_cfg, created_ok = load_file(path);
        return created_cfg, created_ok, true;
    }
    return cfg, false, false;
}
