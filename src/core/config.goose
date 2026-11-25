// Server configuration model, YAML-subset parser, ops.txt merge, and LIVINGWORLD_*/LW_* env overrides.
namespace config;

import std;
import os;

const MAX_CONFIG_OPS: i64 = 64;

struct WeatherDurations {
    clear_min_sec:   i32 = 600,
    clear_max_sec:   i32 = 1800,
    rain_min_sec:    i32 = 180,
    rain_max_sec:    i32 = 420,
    thunder_min_sec: i32 = 120,
    thunder_max_sec: i32 = 300,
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
    bind:          u8[..32] = "0.0.0.0",
    port:          i32      = 19132,
    auth_disabled: bool     = true,
    max_players:   i32      = 20,
    view_distance: i32      = 8,
}

struct Config {
    server_name:      u8[..64]       = "LivingWorld Server",
    motd:             u8[..128]      = "LivingWorld Server (Goose)",
    plugins_dir:      u8[..128]      = "",
    default_gamemode: i32            = 0,
    default_op:       u8[..32]       = "Aofsnorth",
    ops:              u8[..32][..64] = [],
    world:            WorldConfig    = WorldConfig {},
    java:             JavaConfig     = JavaConfig {},
    bedrock:          BedrockConfig  = BedrockConfig {},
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

fn java_address(cfg: Config, out: u8[>..]&) {
    format(out, cfg.java.bind, ":", cfg.java.port);
}

fn bedrock_address(cfg: Config, out: u8[>..]&) {
    format(out, cfg.bedrock.bind, ":", cfg.bedrock.port);
}

fn trim_ws(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n') { a++; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n') { b--; }
    return s[a..b];
}

fn strip_comment(line: const u8[:]) -> const u8[:] {
    var in_double = false;
    var in_single = false;
    for i in line.len {
        let c = line[i];
        if c == '"' && !in_single { in_double = !in_double; }
        else if c == '\'' && !in_double { in_single = !in_single; }
        if c == '#' && !in_double && !in_single { return line[..i]; }
    }
    return line;
}

fn unquote(s: const u8[:]) -> const u8[:] {
    let t = trim_ws(s);
    if t.len >= 2 && ((t[0] == '"' && t[t.len - 1] == '"') || (t[0] == '\'' && t[t.len - 1] == '\'')) {
        return t[1..t.len - 1];
    }
    return t;
}

fn parse_i64(s: const u8[:], fallback: i64) -> i64 {
    let t = unquote(s);
    if t.len == 0 { return fallback; }
    var neg = false;
    var idx: i64 = 0;
    if t[0] == '-' { neg = true; idx = 1; }
    else if t[0] == '+' { idx = 1; }
    if idx >= t.len { return fallback; }
    var acc: u64 = 0;
    let limit: u64 = if neg { 9223372036854775808 } else { 9223372036854775807 };
    while idx < t.len {
        let c = t[idx];
        if c < '0' || c > '9' { return fallback; }
        let digit: u64 = c - '0';
        if acc > (limit - digit) / 10 { return fallback; }
        acc = acc * 10 + digit;
        idx++;
    }
    if neg {
        if acc == 9223372036854775808 { return (-9223372036854775807) - 1; }
        return -(acc as! i64);
    }
    return acc as! i64;
}

fn parse_f64(s: const u8[:], fallback: f64) -> f64 {
    let t = unquote(s);
    if t.len == 0 { return fallback; }
    var idx: i64 = 0;
    var neg = false;
    if t[0] == '-' { neg = true; idx = 1; }
    else if t[0] == '+' { idx = 1; }
    if idx >= t.len { return fallback; }

    var int_part: f64 = 0.0;
    var digits = 0;
    while idx < t.len && t[idx] >= '0' && t[idx] <= '9' {
        int_part = int_part * 10.0 + (t[idx] - '0');
        digits++;
        idx++;
    }
    var frac_part:  f64 = 0.0;
    var frac_scale: f64 = 1.0;
    if idx < t.len && t[idx] == '.' {
        idx++;
        while idx < t.len && t[idx] >= '0' && t[idx] <= '9' {
            frac_part = frac_part * 10.0 + (t[idx] - '0');
            frac_scale *= 10.0;
            digits++;
            idx++;
        }
    }
    if digits == 0 { return fallback; }
    var val = int_part + frac_part / frac_scale;

    if idx < t.len && (t[idx] == 'e' || t[idx] == 'E') {
        idx++;
        var eneg = false;
        if idx < t.len && t[idx] == '-' { eneg = true; idx++; }
        else if idx < t.len && t[idx] == '+' { idx++; }
        var edigits = 0;
        var exp_val: i32 = 0;
        while idx < t.len && t[idx] >= '0' && t[idx] <= '9' {
            if exp_val < 1000 { exp_val = exp_val * 10 + (t[idx] - '0'); }
            edigits++;
            idx++;
        }
        if edigits == 0 { return fallback; }
        var p: f64 = 1.0;
        var k: i32 = 0;
        while k < exp_val && k < 308 {
            p *= 10.0;
            k++;
        }
        if eneg { val = val / p; } else { val = val * p; }
    }
    if idx != t.len { return fallback; }
    return if neg { -val } else { val };
}

fn parse_bool(s: const u8[:], fallback: bool) -> bool {
    let t = unquote(s);
    if eq_ignore_case(t, "true") || t == "1" || eq_ignore_case(t, "yes") { return true; }
    if eq_ignore_case(t, "false") || t == "0" || eq_ignore_case(t, "no") { return false; }
    return fallback;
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

fn parse_yaml(text: const u8[:]) -> Config {
    var cfg = default_config();
    var section: i32 = 0;    // 0=root, 1=world, 2=java, 3=bedrock
    var subsec:  i32 = 0;    // 0=none, 1=ops, 2=world.spawn, 3=world.weatherDurations
    var saw_ops = false;
    var pos: i64 = 0;

    while pos < text.len {
        var end = pos;
        while end < text.len && text[end] != '\n' { end++; }
        let raw_line = strip_comment(text[pos..end]);
        pos = end + 1;

        var indent: i64 = 0;
        while indent < raw_line.len && (raw_line[indent] == ' ' || raw_line[indent] == '\t') { indent++; }
        let line = trim_ws(raw_line);
        if line.len == 0 { continue; }

        // YAML list item under root ops: (e.g. "  - Aofsnorth")
        if line.len > 2 && line[0] == '-' && line[1] == ' ' && section == 0 && subsec == 1 {
            add_op(cfg, unquote(line[2..]));
            continue;
        }

        // Split key: value
        var colon: i64 = -1;
        for i in line.len {
            if line[i] == ':' {
                colon = i;
                break;
            }
        }
        if colon < 0 { continue; }
        let key = trim_ws(line[..colon]);
        let val = unquote(line[colon + 1..]);

        if indent == 0 {
            subsec = 0;
            if key == "world" { section = 1; continue; }
            if key == "java" { section = 2; continue; }
            if key == "bedrock" { section = 3; continue; }
            section = 0;
            if key == "ops" {
                subsec = 1;
                if !saw_ops {
                    saw_ops = true;
                    cfg.ops.clear();
                    cfg.default_op.clear();
                }
                // Handle inline empty/single-line ops list: ops: [Alice, Bob]
                let raw_val = trim_ws(line[colon + 1..]);
                if raw_val.len >= 2 && raw_val[0] == '[' && raw_val[raw_val.len - 1] == ']' {
                    let inner = raw_val[1..raw_val.len - 1];
                    var p: i64 = 0;
                    while p < inner.len {
                        var comma = p;
                        while comma < inner.len && inner[comma] != ',' { comma++; }
                        add_op(cfg, unquote(inner[p..comma]));
                        p = comma + 1;
                    }
                }
            } else if key == "serverName" { copy_limited64(cfg.server_name, val); }
            else if key == "motd" { copy_limited128(cfg.motd, val); }
            else if key == "pluginsDir" { copy_limited128(cfg.plugins_dir, val); }
            else if key == "defaultGamemode" { cfg.default_gamemode = parse_i64(val, 0) as i32; }
        } else if section == 1 {
            if key == "spawn" && val.len == 0 { subsec = 2; continue; }
            if key == "weatherDurations" && val.len == 0 { subsec = 3; continue; }
            if indent <= 2 { subsec = 0; }

            if subsec == 2 {
                if key == "x" { cfg.world.spawn_x = parse_f64(val, 0.0); }
                else if key == "y" { cfg.world.spawn_y = parse_f64(val, 64.0); }
                else if key == "z" { cfg.world.spawn_z = parse_f64(val, 0.0); }
                else if key == "yaw" { cfg.world.spawn_yaw = parse_f64(val, 0.0) as f32; }
                else if key == "pitch" { cfg.world.spawn_pitch = parse_f64(val, 0.0) as f32; }
            } else if subsec == 3 {
                if key == "clearMinSeconds" { cfg.world.weather_durations.clear_min_sec = parse_i64(val, 600) as i32; }
                else if key == "clearMaxSeconds" { cfg.world.weather_durations.clear_max_sec = parse_i64(val, 1800) as i32; }
                else if key == "rainMinSeconds" { cfg.world.weather_durations.rain_min_sec = parse_i64(val, 180) as i32; }
                else if key == "rainMaxSeconds" { cfg.world.weather_durations.rain_max_sec = parse_i64(val, 420) as i32; }
                else if key == "thunderMinSeconds" { cfg.world.weather_durations.thunder_min_sec = parse_i64(val, 120) as i32; }
                else if key == "thunderMaxSeconds" { cfg.world.weather_durations.thunder_max_sec = parse_i64(val, 300) as i32; }
            } else {
                if key == "type" { copy_limited(cfg.world.world_type, val); }
                else if key == "seed" { cfg.world.seed = parse_i64(val, 0); }
                else if key == "persistence" { cfg.world.persistence = parse_bool(val, true); }
                else if key == "directory" { copy_limited64(cfg.world.directory, val); }
                else if key == "autosaveSeconds" { cfg.world.autosave_seconds = parse_i64(val, 300) as i32; }
                else if key == "difficulty" { copy_limited(cfg.world.difficulty, val); }
                else if key == "spawnMobs" { cfg.world.spawn_mobs = parse_bool(val, true); }
                else if key == "spawnMode" {
                    if eq_ignore_case(val, "bedrock") { copy_limited(cfg.world.spawn_mode, "bedrock"); }
                    else { copy_limited(cfg.world.spawn_mode, "java"); }
                }
                else if key == "dayNightCycle" { cfg.world.day_night_cycle = parse_bool(val, true); }
                else if key == "alwaysDay" { cfg.world.always_day = parse_bool(val, false); }
                else if key == "weatherCycle" { cfg.world.weather_cycle = parse_bool(val, true); }
                else if key == "locatorBar" { cfg.world.locator_bar = parse_bool(val, true); }
                else if key == "x" { cfg.world.spawn_x = parse_f64(val, 0.0); }
                else if key == "y" { cfg.world.spawn_y = parse_f64(val, 64.0); }
                else if key == "z" { cfg.world.spawn_z = parse_f64(val, 0.0); }
                else if key == "yaw" { cfg.world.spawn_yaw = parse_f64(val, 0.0) as f32; }
                else if key == "pitch" { cfg.world.spawn_pitch = parse_f64(val, 0.0) as f32; }
                else if key == "clearMinSeconds" { cfg.world.weather_durations.clear_min_sec = parse_i64(val, 600) as i32; }
                else if key == "clearMaxSeconds" { cfg.world.weather_durations.clear_max_sec = parse_i64(val, 1800) as i32; }
                else if key == "rainMinSeconds" { cfg.world.weather_durations.rain_min_sec = parse_i64(val, 180) as i32; }
                else if key == "rainMaxSeconds" { cfg.world.weather_durations.rain_max_sec = parse_i64(val, 420) as i32; }
                else if key == "thunderMinSeconds" { cfg.world.weather_durations.thunder_min_sec = parse_i64(val, 120) as i32; }
                else if key == "thunderMaxSeconds" { cfg.world.weather_durations.thunder_max_sec = parse_i64(val, 300) as i32; }
            }
        } else if section == 2 {
            if key == "bind" { copy_limited32(cfg.java.bind, val); }
            else if key == "port" { cfg.java.port = parse_i64(val, 25565) as i32; }
            else if key == "onlineMode" { cfg.java.online_mode = parse_bool(val, false); }
            else if key == "maxPlayers" { cfg.java.max_players = parse_i64(val, 20) as i32; }
            else if key == "viewDistance" { cfg.java.view_distance = parse_i64(val, 10) as i32; }
            else if key == "simulationDistance" { cfg.java.simulation_distance = parse_i64(val, 10) as i32; }
            else if key == "mineSkinAPIKey" { copy_limited128(cfg.java.mineskin_api_key, val); }
            else if key == "skinSource" { copy_limited(cfg.java.skin_source, val); }
            else if key == "bedrockHDSkins" { cfg.java.bedrock_hd_skins = parse_bool(val, true); }
        } else if section == 3 {
            if key == "bind" { copy_limited32(cfg.bedrock.bind, val); }
            else if key == "port" { cfg.bedrock.port = parse_i64(val, 19132) as i32; }
            else if key == "authDisabled" { cfg.bedrock.auth_disabled = parse_bool(val, true); }
            else if key == "maxPlayers" { cfg.bedrock.max_players = parse_i64(val, 20) as i32; }
            else if key == "viewDistance" { cfg.bedrock.view_distance = parse_i64(val, 8) as i32; }
        }
    }
    apply_env_overrides(cfg);
    return cfg;
}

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
