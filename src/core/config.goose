// Server configuration model, YAML-subset parser, and LW_* env overrides.
namespace config;

import std;
import os;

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
    persistence:       bool             = true,
    directory:         u8[..64]         = "worlds",
    autosave_seconds:  i32              = 300,
    difficulty:        u8[..16]         = "normal",
    spawn_mobs:        bool             = true,
    day_night_cycle:   bool             = true,
    always_day:        bool             = false,
    weather_cycle:     bool             = true,
    locator_bar:       bool             = true,
    weather_durations: WeatherDurations = WeatherDurations {},
}

struct JavaConfig {
    bind:                u8[..32] = "0.0.0.0",
    port:                i32      = 25565,
    online_mode:         bool     = false,
    max_players:         i32      = 20,
    view_distance:       i32      = 10,
    simulation_distance: i32      = 10,
    skin_source:         u8[..16] = "auto",
    bedrock_hd_skins:    bool     = true,
    debug_chunks:        bool     = false,
}

struct BedrockConfig {
    bind:          u8[..32] = "0.0.0.0",
    port:          i32      = 19132,
    auth_disabled: bool     = true,
    max_players:   i32      = 20,
    view_distance: i32      = 8,
}

struct Config {
    server_name:      u8[..64]      = "LivingWorld Server",
    motd:             u8[..128]     = "LivingWorld Server (Goose)",
    default_gamemode: i32           = 0,
    default_op:       u8[..32]      = "Aofsnorth",
    world:            WorldConfig   = WorldConfig {},
    java:             JavaConfig    = JavaConfig {},
    bedrock:          BedrockConfig = BedrockConfig {},
}

fn default_config() -> Config {
    return Config {};
}

fn trim_ws(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n') { a++; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n') { b--; }
    return s[a..b];
}

fn strip_comment(line: const u8[:]) -> const u8[:] {
    var in_quote = false;
    for i in line.len {
        let c = line[i];
        if c == '"' { in_quote = !in_quote; }
        if c == '#' && !in_quote { return line[..i]; }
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
    if idx >= t.len { return fallback; }
    var acc: i64 = 0;
    while idx < t.len {
        let c = t[idx];
        if c < '0' || c > '9' { return fallback; }
        acc = acc * 10 + (c - '0');
        idx++;
    }
    return if neg { -acc } else { acc };
}

fn parse_bool(s: const u8[:], fallback: bool) -> bool {
    let t = unquote(s);
    if t == "true" || t == "1" || t == "yes" { return true; }
    if t == "false" || t == "0" || t == "no" { return false; }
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

fn parse_yaml(text: const u8[:]) -> Config {
    var cfg = default_config();
    var section: i32 = 0; // 0=root, 1=world, 2=java, 3=bedrock
    var pos:     i64 = 0;
    while pos < text.len {
        var end = pos;
        while end < text.len && text[end] != '\n' { end++; }
        let raw_line = strip_comment(text[pos..end]);
        pos = end + 1;

        var indent: i64 = 0;
        while indent < raw_line.len && raw_line[indent] == ' ' { indent++; }
        let line = trim_ws(raw_line);
        if line.len == 0 { continue; }

        // List item under root (e.g. ops: - Aofsnorth)
        if line.len > 2 && line[0] == '-' && line[1] == ' ' && section == 0 {
            copy_limited32(cfg.default_op, unquote(line[2..]));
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
            if key == "world" { section = 1; continue; }
            if key == "java" { section = 2; continue; }
            if key == "bedrock" { section = 3; continue; }
            section = 0;
            if key == "serverName" { copy_limited64(cfg.server_name, val); }
            else if key == "motd" { copy_limited128(cfg.motd, val); }
            else if key == "defaultGamemode" { cfg.default_gamemode = parse_i64(val, 0) as i32; }
        } else if section == 1 {
            if key == "type" { copy_limited(cfg.world.world_type, val); }
            else if key == "seed" { cfg.world.seed = parse_i64(val, 0); }
            else if key == "persistence" { cfg.world.persistence = parse_bool(val, true); }
            else if key == "directory" { copy_limited64(cfg.world.directory, val); }
            else if key == "autosaveSeconds" { cfg.world.autosave_seconds = parse_i64(val, 300) as i32; }
            else if key == "difficulty" { copy_limited(cfg.world.difficulty, val); }
            else if key == "spawnMobs" { cfg.world.spawn_mobs = parse_bool(val, true); }
            else if key == "dayNightCycle" { cfg.world.day_night_cycle = parse_bool(val, true); }
            else if key == "alwaysDay" { cfg.world.always_day = parse_bool(val, false); }
            else if key == "weatherCycle" { cfg.world.weather_cycle = parse_bool(val, true); }
            else if key == "locatorBar" { cfg.world.locator_bar = parse_bool(val, true); }
            else if key == "x" { cfg.world.spawn_x = parse_i64(val, 0); }
            else if key == "y" { cfg.world.spawn_y = parse_i64(val, 64); }
            else if key == "z" { cfg.world.spawn_z = parse_i64(val, 0); }
            else if key == "clearMinSeconds" { cfg.world.weather_durations.clear_min_sec = parse_i64(val, 600) as i32; }
            else if key == "clearMaxSeconds" { cfg.world.weather_durations.clear_max_sec = parse_i64(val, 1800) as i32; }
            else if key == "rainMinSeconds" { cfg.world.weather_durations.rain_min_sec = parse_i64(val, 180) as i32; }
            else if key == "rainMaxSeconds" { cfg.world.weather_durations.rain_max_sec = parse_i64(val, 420) as i32; }
            else if key == "thunderMinSeconds" { cfg.world.weather_durations.thunder_min_sec = parse_i64(val, 120) as i32; }
            else if key == "thunderMaxSeconds" { cfg.world.weather_durations.thunder_max_sec = parse_i64(val, 300) as i32; }
        } else if section == 2 {
            if key == "bind" { copy_limited32(cfg.java.bind, val); }
            else if key == "port" { cfg.java.port = parse_i64(val, 25565) as i32; }
            else if key == "onlineMode" { cfg.java.online_mode = parse_bool(val, false); }
            else if key == "maxPlayers" { cfg.java.max_players = parse_i64(val, 20) as i32; }
            else if key == "viewDistance" { cfg.java.view_distance = parse_i64(val, 10) as i32; }
            else if key == "simulationDistance" { cfg.java.simulation_distance = parse_i64(val, 10) as i32; }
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

fn apply_env_overrides(cfg: Config&) {
    var buf: u8[>..] = [];
    if env("LW_DEFAULT_GAMEMODE", buf) {
        cfg.default_gamemode = parse_i64(buf, cfg.default_gamemode) as i32;
    }
    var buf2: u8[>..] = [];
    if env("LW_DIFFICULTY", buf2) {
        copy_limited(cfg.world.difficulty, buf2);
    }
    var buf3: u8[>..] = [];
    if env("LW_ONLINE_MODE", buf3) {
        cfg.java.online_mode = parse_bool(buf3, cfg.java.online_mode);
    }
    var buf4: u8[>..] = [];
    if env("LW_SKIN_MODE", buf4) {
        copy_limited(cfg.java.skin_source, buf4);
    }
}

fn load_file(path: const u8[:]) -> Config, bool {
    var content: u8[>..] = [];
    if !read_file(path, content) {
        return default_config(), false;
    }
    return parse_yaml(content), true;
}
