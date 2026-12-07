// Server configuration model, YAML-subset parser, ops.txt merge, and LIVINGWORLD_*/LW_* env overrides.
//
// Public invariants:
// - All config structs use fixed-capacity inline storage (`MAX_CONFIG_OPS = 64`, max 32 resource pack entries).
// - `copy_limited*` helpers clear `dst` before copying and silently truncate to destination capacity.
// - `add_op` / `is_op` match ASCII case-insensitively after trimming; `is_op` falls back to `default_op` only when `ops` is empty.
namespace config;

import std;
import os;

const MAX_CONFIG_OPS: i64 = 64;

const SERVER_MODE_CROSSPLAY: u8 = 0;
const SERVER_MODE_JAVA:      u8 = 1;
const SERVER_MODE_BEDROCK:   u8 = 2;
const SERVER_MODE_INVALID:   u8 = 255;

struct WeatherDurations {
    clear_min_sec:   i32 = 600,
    clear_max_sec:   i32 = 9000,
    rain_min_sec:    i32 = 600,
    rain_max_sec:    i32 = 1200,
    thunder_min_sec: i32 = 180,
    thunder_max_sec: i32 = 780,
}

struct WorldConfig {
    world_type:        u8[..16]         = "overworld",
    seed:              i64              = 0,
    spawn_x:           f64              = 0.0,
    spawn_y:           f64              = 64.0,
    spawn_z:           f64              = 0.0,
    spawn_yaw:         f32              = 0.0,
    spawn_pitch:       f32              = 0.0,
    persistence:       bool             = true,
    directory:         u8[..64]         = "worlds",
    autosave_seconds:  i32              = 300,
    difficulty:        u8[..16]         = "normal",
    spawn_mobs:        bool             = true,
    spawn_mode:        u8[..16]         = "java",
    day_night_cycle:   bool             = true,
    always_day:        bool             = false,
    weather_cycle:     bool             = true,
    locator_bar:       bool             = true,
    weather_durations: WeatherDurations = WeatherDurations {},
}

struct JavaConfig {
    bind:                u8[..32]  = "0.0.0.0",
    port:                i32       = 25565,
    online_mode:         bool      = false,
    max_players:         i32       = 20,
    view_distance:       i32       = 10,
    simulation_distance: i32       = 10,
    mineskin_api_key:    u8[..128] = "",
    skin_source:         u8[..16]  = "auto",
    bedrock_hd_skins:    bool      = true,
    debug_chunks:        bool      = false,
}

struct BedrockConfig {
    bind:                  u8[..32]  = "0.0.0.0",
    advertise_ip:          u8[..64]  = "",
    port:                  i32       = 19132,
    auth_disabled:         bool      = false,
    max_players:           i32       = 20,
    view_distance:         i32       = 10,
    resource_pack_path:    u8[..128] = "",
    resource_pack_subpack: u8[..64]  = "",
}

enum PackAudience {
    Both,
    Java,
    Bedrock,
    Disabled,
}

struct ResourcePackConfig {
    path:     u8[..128]    = "",
    editions: PackAudience = PackAudience.Both,
    subpack:  u8[..64]     = "",
    required: bool         = false,
}

struct ResourcePacksConfig {
    directory:      u8[..128]                = "packs",
    auto_discover:  bool                     = true,
    java_http_port: i32                      = 25567,
    java_base_url:  u8[..128]                = "",
    entries:        ResourcePackConfig[..32] = [],
}

struct ExtensionsProvidersConfig {
    native_enabled:          bool = false,
    bukkit_enabled:          bool = false,
    fabric_enabled:          bool = false,
    forge_enabled:           bool = false,
    nukkit_enabled:          bool = false,
    pocketmine_enabled:      bool = false,
    dragonfly_enabled:       bool = false,
    endstone_enabled:        bool = false,
    levilamina_enabled:      bool = false,
    bedrock_addons_enabled:  bool = false,
    java_data_packs_enabled: bool = false,
}

struct ExtensionsConfig {
    enabled:       bool                      = false,
    auto_discover: bool                      = true,
    directory:     u8[..128]                 = "extensions",
    providers:     ExtensionsProvidersConfig = ExtensionsProvidersConfig {},
}

struct Config {
    server_name:      u8[..64]            = "LivingWorld Server",
    motd:             u8[..128]           = "LivingWorld Server",
    server_mode:      u8                  = SERVER_MODE_CROSSPLAY,
    plugins_dir:      u8[..128]           = "",
    default_gamemode: i32                 = 0,
    mechanics_mode:   u8[..16]            = "java",
    default_op:       u8[..32]            = "",
    ops:              u8[..32][..64]      = [],
    world:            WorldConfig         = WorldConfig {},
    java:             JavaConfig          = JavaConfig {},
    bedrock:          BedrockConfig       = BedrockConfig {},
    resource_packs:   ResourcePacksConfig = ResourcePacksConfig {},
    extensions:       ExtensionsConfig    = ExtensionsConfig {},
}

fn default_config() -> Config {
    return Config {};
}

fn ascii_lower(c: u8) -> u8 {
    return if c >= 'A' && c <= 'Z' { c + 32 } else { c };
}

fn eq_ignore_case(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if ascii_lower(a[i]) != ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn difficulty_byte(w: WorldConfig) -> u8 {
    if eq_ignore_case(w.difficulty, "peaceful") { return 0; }
    if eq_ignore_case(w.difficulty, "easy") { return 1; }
    if eq_ignore_case(w.difficulty, "hard") { return 3; }
    return 2; // normal
}

fn format_host_port(host: const u8[:], port: i32, out: u8[>..]&) {
    var has_colon = false;
    for i in host.len {
        if host[i] == ':' {
            has_colon = true;
            break;
        }
    }
    let bracketed = host.len >= 2 && host[0] == '[' && host[host.len - 1] == ']';
    if has_colon && !bracketed {
        format(out, "[", host, "]:", port);
    } else {
        format(out, host, ":", port);
    }
}

fn java_address(cfg: Config, out: u8[>..]&) {
    format_host_port(cfg.java.bind, cfg.java.port, out);
}

fn bedrock_address(cfg: Config, out: u8[>..]&) {
    format_host_port(cfg.bedrock.bind, cfg.bedrock.port, out);
}

fn copy_limited(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}

fn copy_limited32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 32 { src.len } else { 32 };
    for i in n { dst.push(src[i]); }
}

fn copy_limited64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy_limited128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 128 { src.len } else { 128 };
    for i in n { dst.push(src[i]); }
}

// Add operator name to cfg.ops (case-insensitive dedup); preserves first op in cfg.default_op.
fn add_op(cfg: Config&, username: const u8[:]) {
    let clean = trim_ws(username);
    if clean.len == 0 { return; }
    for existing in cfg.ops {
        if eq_ignore_case(existing, clean) { return; }
    }
    if cfg.ops.len < MAX_CONFIG_OPS {
        var entry: u8[..32] = "";
        copy_limited32(entry, clean);
        cfg.ops.push(entry);
    }
    if cfg.default_op.len == 0 {
        copy_limited32(cfg.default_op, clean);
    }
}

// Report whether username is an operator (case-insensitive, matching Go Config.IsOp).
fn is_op(cfg: Config&, username: const u8[:]) -> bool {
    let clean = trim_ws(username);
    if clean.len == 0 { return false; }
    for op in cfg.ops {
        if eq_ignore_case(op, clean) { return true; }
    }
    if cfg.ops.len == 0 && cfg.default_op.len > 0 {
        return eq_ignore_case(cfg.default_op, clean);
    }
    return false;
}

fn parse_server_mode(s: const u8[:]) -> u8 {
    let clean = trim_ws(s);
    if eq_ignore_case(clean, "crossplay") || eq_ignore_case(clean, "both") {
        return SERVER_MODE_CROSSPLAY;
    }
    if eq_ignore_case(clean, "java") || eq_ignore_case(clean, "java-only") || eq_ignore_case(clean, "java_only") {
        return SERVER_MODE_JAVA;
    }
    if eq_ignore_case(clean, "bedrock") || eq_ignore_case(clean, "bedrock-only") || eq_ignore_case(clean, "bedrock_only") {
        return SERVER_MODE_BEDROCK;
    }
    return SERVER_MODE_INVALID;
}

fn server_mode_name(mode: u8) -> const u8[:] {
    if mode == SERVER_MODE_CROSSPLAY { return "crossplay"; }
    if mode == SERVER_MODE_JAVA { return "java"; }
    if mode == SERVER_MODE_BEDROCK { return "bedrock"; }
    return "invalid";
}

fn java_enabled(cfg: Config&) -> bool {
    return cfg.server_mode == SERVER_MODE_CROSSPLAY || cfg.server_mode == SERVER_MODE_JAVA;
}

fn bedrock_enabled(cfg: Config&) -> bool {
    return cfg.server_mode == SERVER_MODE_CROSSPLAY || cfg.server_mode == SERVER_MODE_BEDROCK;
}
