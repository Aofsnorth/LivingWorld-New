// Environment variable overrides, ops.txt merging, and config file loader.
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
