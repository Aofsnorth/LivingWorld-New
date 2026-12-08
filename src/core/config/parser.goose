// YAML configuration parser & primitive value parsers.
//
// Public invariants:
// - Total, panic-free parsers: invalid integers, floats, or booleans return caller-provided `fallback`.
// - `parse_i64` guards against signed 64-bit overflow (including `i64::MIN`); `parse_f64` caps exponent loops at 308.
// - `parse_yaml` starts from `default_config()`, caps `resource_packs.entries` at 32, normalizes
//   `mechanics_mode`/`spawn_mode` to `"bedrock"` or `"java"`, and applies environment overrides last.
namespace config;

import std;
import core.config.types;

fn trim_ws(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n') { a++; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n') { b--; }
    return s[a..b];
}

fn cfpr_is_quote_boundary(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == ':' || c == '[' || c == ',';
}

fn strip_comment(line: const u8[:]) -> const u8[:] {
    var in_double = false;
    var in_single = false;
    var escaped = false;
    for i in line.len {
        let c = line[i];
        if in_double {
            if escaped { escaped = false; }
            else if c == '\\' { escaped = true; }
            else if c == '"' { in_double = false; }
        } else if in_single {
            if c == '\'' { in_single = false; }
        } else {
            if c == '"' && (i == 0 || cfpr_is_quote_boundary(line[i - 1])) {
                in_double = true;
            } else if c == '\'' && (i == 0 || cfpr_is_quote_boundary(line[i - 1])) {
                in_single = true;
            } else if c == '#' && (i == 0 || line[i - 1] == ' ' || line[i - 1] == '\t') {
                return line[..i];
            }
        }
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

const F64_MAX_FINITE: f64 = 1.7976931348623157e308;
const F32_MAX_FINITE: f64 = 3.4028234663852886e38;

fn parse_i32_bounded(s: const u8[:], min_v: i32, max_v: i32, fallback: i32) -> i32 {
    let min64: i64 = min_v;
    let max64: i64 = max_v;
    let v = parse_i64(s, min64 - 1);
    if v < min64 || v > max64 { return fallback; }
    return v as i32;
}

fn is_finite_f64(v: f64) -> bool {
    return v == v && v <= F64_MAX_FINITE && v >= -F64_MAX_FINITE;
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
        if !is_finite_f64(int_part) { return fallback; }
        digits++;
        idx++;
    }
    var frac_part:   f64 = 0.0;
    var frac_scale:  f64 = 1.0;
    var frac_digits: i32 = 0;
    if idx < t.len && t[idx] == '.' {
        idx++;
        while idx < t.len && t[idx] >= '0' && t[idx] <= '9' {
            if frac_digits < 18 {
                frac_part = frac_part * 10.0 + (t[idx] - '0');
                frac_scale *= 10.0;
                frac_digits++;
            }
            digits++;
            idx++;
        }
    }
    if digits == 0 { return fallback; }
    var val = int_part + frac_part / frac_scale;
    if !is_finite_f64(val) { return fallback; }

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
        if !eneg && exp_val > 308 {
            if val != 0.0 { return fallback; }
        } else if eneg && exp_val > 324 {
            val = 0.0;
        } else {
            var rem = exp_val;
            while rem > 0 {
                let step = if rem > 308 { 308 } else { rem };
                var p: f64 = 1.0;
                var k: i32 = 0;
                while k < step {
                    p *= 10.0;
                    k++;
                }
                if eneg { val = val / p; } else { val = val * p; }
                rem -= step;
            }
        }
    }
    if idx != t.len || !is_finite_f64(val) { return fallback; }
    return if neg { -val } else { val };
}

fn parse_f32_finite(s: const u8[:], fallback: f32) -> f32 {
    let fb64: f64 = fallback;
    let v = parse_f64(s, fb64);
    if !is_finite_f64(v) || v > F32_MAX_FINITE || v < -F32_MAX_FINITE {
        return fallback;
    }
    return v as f32;
}

fn is_safe_world_directory(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 64 { return false; }
    var seg_start: i64 = 0;
    for i in s.len {
        let c = s[i];
        if c < 32 || c == 127 { return false; }
        if c == '/' || c == '\\' {
            if i - seg_start == 2 && s[seg_start] == '.' && s[seg_start + 1] == '.' {
                return false;
            }
            seg_start = i + 1;
        }
    }
    if s.len - seg_start == 2 && s[seg_start] == '.' && s[seg_start + 1] == '.' {
        return false;
    }
    return true;
}

fn parse_bool(s: const u8[:], fallback: bool) -> bool {
    let t = unquote(s);
    if eq_ignore_case(t, "true") || t == "1" || eq_ignore_case(t, "yes") { return true; }
    if eq_ignore_case(t, "false") || t == "0" || eq_ignore_case(t, "no") { return false; }
    return fallback;
}

fn parse_yaml(text: const u8[:]) -> Config {
    var cfg = default_config();
    var section:         i32 = 0;    // 0=root, 1=world, 2=java, 3=bedrock, 4=mechanics, 5=resourcePacks, 6=extensions
    var subsec:          i32 = 0;    // 0=none, 1=ops/pack, 2=world.spawn, 3=world.weatherDurations, 100..111=extensions.providers
    var subsec_indent:   i64 = 0;
    var provider_indent: i64 = 0;
    var saw_ops = false;
    var saw_ext_dir = false;
    var saw_mechanics_mode = false;
    var saw_spawn_mode = false;
    var pos: i64 = 0;
    if text.len >= 3 && text[0] == 0xEF && text[1] == 0xBB && text[2] == 0xBF {
        pos = 3;
    }

    while pos < text.len {
        var end = pos;
        while end < text.len && text[end] != '\n' { end++; }
        let raw_line = strip_comment(text[pos..end]);
        pos = end + 1;

        var indent: i64 = 0;
        while indent < raw_line.len && (raw_line[indent] == ' ' || raw_line[indent] == '\t') { indent++; }
        let line = trim_ws(raw_line);
        if line.len == 0 { continue; }
        let pack_item = section == 5 && indent > 0 && line.len >= 2 && line[..2] == "- ";
        let setting = if pack_item { trim_ws(line[2..]) } else { line };

        // YAML list item under root ops: (e.g. "  - Aofsnorth")
        if line.len > 2 && line[0] == '-' && line[1] == ' ' && section == 0 && subsec == 1 {
            add_op(cfg, unquote(line[2..]));
            continue;
        }

        // Split key: value
        var colon: i64 = -1;
        for i in setting.len {
            if setting[i] == ':' {
                colon = i;
                break;
            }
        }
        if colon < 0 { continue; }
        let key = trim_ws(setting[..colon]);
        let val = unquote(setting[colon + 1..]);

        if indent == 0 {
            subsec = 0;
            subsec_indent = 0;
            provider_indent = 0;
            if key == "world" { section = 1; continue; }
            if key == "java" { section = 2; continue; }
            if key == "bedrock" { section = 3; continue; }
            if key == "mechanics" { section = 4; continue; }
            if key == "resourcePacks" { section = 5; continue; }
            if key == "extensions" { section = 6; continue; }
            section = 0;
            if key == "ops" {
                subsec = 1;
                if !saw_ops {
                    saw_ops = true;
                    cfg.ops.clear();
                    cfg.default_op.clear();
                }
                // Handle inline empty/single-line ops list: ops: [Alice, Bob]
                let raw_val = trim_ws(setting[colon + 1..]);
                if raw_val.len >= 2 && raw_val[0] == '[' && raw_val[raw_val.len - 1] == ']' {
                    let inner = raw_val[1..raw_val.len - 1];
                    var p: i64 = 0;
                    while p < inner.len {
                        var comma = p;
                        while comma < inner.len && inner[comma] != ',' { comma++; }
                        add_op(cfg, unquote(inner[p..comma]));
                        p = comma + 1;
                    }
                    subsec = 0;
                }
            } else if key == "serverName" { copy_limited64(cfg.server_name, val); }
            else if key == "motd" { copy_limited128(cfg.motd, val); }
            else if key == "serverMode" || key == "server_mode" {
                if val.len > 0 { cfg.server_mode = parse_server_mode(val); }
            } else if key == "pluginsDir" {
                copy_limited128(cfg.plugins_dir, val);
                if val.len > 0 && !saw_ext_dir {
                    copy_limited128(cfg.extensions.directory, val);
                }
            } else if key == "defaultGamemode" { cfg.default_gamemode = parse_i32_bounded(val, 0, 3, 0); }
            else if key == "mechanics_mode" || key == "mechanicsMode" {
                saw_mechanics_mode = true;
                if eq_ignore_case(val, "bedrock") { copy_limited(cfg.mechanics_mode, "bedrock"); }
                else { copy_limited(cfg.mechanics_mode, "java"); }
            }
        } else if section == 1 {
            if key == "spawn" && val.len == 0 { subsec = 2; subsec_indent = indent; continue; }
            if key == "weatherDurations" && val.len == 0 { subsec = 3; subsec_indent = indent; continue; }
            if subsec != 0 && indent <= subsec_indent { subsec = 0; }

            if subsec == 2 {
                if key == "x" { cfg.world.spawn_x = parse_f64(val, 0.0); }
                else if key == "y" { cfg.world.spawn_y = parse_f64(val, 64.0); }
                else if key == "z" { cfg.world.spawn_z = parse_f64(val, 0.0); }
                else if key == "yaw" { cfg.world.spawn_yaw = parse_f32_finite(val, 0.0); }
                else if key == "pitch" { cfg.world.spawn_pitch = parse_f32_finite(val, 0.0); }
            } else if subsec == 3 {
                if key == "clearMinSeconds" { cfg.world.weather_durations.clear_min_sec = parse_i32_bounded(val, 0, 86400, 600); }
                else if key == "clearMaxSeconds" { cfg.world.weather_durations.clear_max_sec = parse_i32_bounded(val, 0, 86400, 9000); }
                else if key == "rainMinSeconds" { cfg.world.weather_durations.rain_min_sec = parse_i32_bounded(val, 0, 86400, 600); }
                else if key == "rainMaxSeconds" { cfg.world.weather_durations.rain_max_sec = parse_i32_bounded(val, 0, 86400, 1200); }
                else if key == "thunderMinSeconds" { cfg.world.weather_durations.thunder_min_sec = parse_i32_bounded(val, 0, 86400, 180); }
                else if key == "thunderMaxSeconds" { cfg.world.weather_durations.thunder_max_sec = parse_i32_bounded(val, 0, 86400, 780); }
            } else {
                if key == "type" { copy_limited(cfg.world.world_type, val); }
                else if key == "seed" { cfg.world.seed = parse_i64(val, 0); }
                else if key == "persistence" { cfg.world.persistence = parse_bool(val, true); }
                else if key == "directory" {
                    if is_safe_world_directory(val) {
                        copy_limited64(cfg.world.directory, val);
                    }
                }
                else if key == "autosaveSeconds" { cfg.world.autosave_seconds = parse_i32_bounded(val, 0, 86400, 300); }
                else if key == "difficulty" { copy_limited(cfg.world.difficulty, val); }
                else if key == "spawnMobs" { cfg.world.spawn_mobs = parse_bool(val, true); }
                else if key == "spawnMode" || key == "spawn_mode" {
                    saw_spawn_mode = true;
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
                else if key == "yaw" { cfg.world.spawn_yaw = parse_f32_finite(val, 0.0); }
                else if key == "pitch" { cfg.world.spawn_pitch = parse_f32_finite(val, 0.0); }
                else if key == "clearMinSeconds" { cfg.world.weather_durations.clear_min_sec = parse_i32_bounded(val, 0, 86400, 600); }
                else if key == "clearMaxSeconds" { cfg.world.weather_durations.clear_max_sec = parse_i32_bounded(val, 0, 86400, 9000); }
                else if key == "rainMinSeconds" { cfg.world.weather_durations.rain_min_sec = parse_i32_bounded(val, 0, 86400, 600); }
                else if key == "rainMaxSeconds" { cfg.world.weather_durations.rain_max_sec = parse_i32_bounded(val, 0, 86400, 1200); }
                else if key == "thunderMinSeconds" { cfg.world.weather_durations.thunder_min_sec = parse_i32_bounded(val, 0, 86400, 180); }
                else if key == "thunderMaxSeconds" { cfg.world.weather_durations.thunder_max_sec = parse_i32_bounded(val, 0, 86400, 780); }
            }
        } else if section == 2 {
            if key == "bind" { copy_limited32(cfg.java.bind, val); }
            else if key == "port" { cfg.java.port = parse_i32_bounded(val, 1, 65535, 25565); }
            else if key == "onlineMode" { cfg.java.online_mode = parse_bool(val, false); }
            else if key == "maxPlayers" { cfg.java.max_players = parse_i32_bounded(val, 1, 100000, 20); }
            else if key == "viewDistance" { cfg.java.view_distance = parse_i32_bounded(val, 2, 32, 10); }
            else if key == "simulationDistance" { cfg.java.simulation_distance = parse_i32_bounded(val, 2, 32, 10); }
            else if key == "mineSkinAPIKey" { copy_limited128(cfg.java.mineskin_api_key, val); }
            else if key == "skinSource" { copy_limited(cfg.java.skin_source, val); }
            else if key == "bedrockHDSkins" { cfg.java.bedrock_hd_skins = parse_bool(val, true); }
        } else if section == 3 {
            if key == "bind" { copy_limited32(cfg.bedrock.bind, val); }
            else if key == "advertiseIp" { copy_limited64(cfg.bedrock.advertise_ip, val); }
            else if key == "port" { cfg.bedrock.port = parse_i32_bounded(val, 1, 65535, 19132); }
            else if key == "authDisabled" { cfg.bedrock.auth_disabled = parse_bool(val, false); }
            else if key == "maxPlayers" { cfg.bedrock.max_players = parse_i32_bounded(val, 1, 100000, 20); }
            else if key == "viewDistance" { cfg.bedrock.view_distance = parse_i32_bounded(val, 2, 32, 10); }
            else if key == "resourcePackPath" { copy_limited128(cfg.bedrock.resource_pack_path, val); }
            else if key == "resourcePackSubpack" { copy_limited64(cfg.bedrock.resource_pack_subpack, val); }
        } else if section == 5 {
            if pack_item {
                if key == "path" && val.len > 0 && val.len <= 128 && cfg.resource_packs.entries.len < 32 {
                    var entry = ResourcePackConfig {};
                    copy_limited128(entry.path, val);
                    cfg.resource_packs.entries.push(entry);
                    subsec = 1;
                    subsec_indent = indent;
                } else {
                    subsec = 0;
                }
            } else if subsec == 1 && indent > subsec_indent && cfg.resource_packs.entries.len > 0 {
                let entry .= cfg.resource_packs.entries[cfg.resource_packs.entries.len - 1];
                if key == "editions" {
                    entry.editions = if eq_ignore_case(val, "both") { PackAudience.Both }
                        else if eq_ignore_case(val, "java") { PackAudience.Java }
                        else if eq_ignore_case(val, "bedrock") { PackAudience.Bedrock }
                        else { PackAudience.Disabled };
                } else if key == "subpack" { copy_limited64(entry.subpack, val); }
                else if key == "required" { entry.required = parse_bool(val, false); }
            } else {
                subsec = 0;
                if key == "directory" { copy_limited128(cfg.resource_packs.directory, val); }
                else if key == "autoDiscover" { cfg.resource_packs.auto_discover = parse_bool(val, true); }
                else if key == "javaHttpPort" {
                    cfg.resource_packs.java_http_port = parse_i32_bounded(val, 1, 65535, cfg.resource_packs.java_http_port);
                } else if key == "javaBaseUrl" { copy_limited128(cfg.resource_packs.java_base_url, val); }
            }
        } else if section == 4 {
            if key == "mode" {
                saw_mechanics_mode = true;
                if eq_ignore_case(val, "bedrock") { copy_limited(cfg.mechanics_mode, "bedrock"); }
                else { copy_limited(cfg.mechanics_mode, "java"); }
            }
        } else if section == 6 {
            if subsec >= 100 && indent <= subsec_indent {
                subsec = 0;
                provider_indent = 0;
            }
            if subsec == 0 {
                if key == "providers" && val.len == 0 { subsec = 100; subsec_indent = indent; provider_indent = 0; continue; }
                if key == "enabled" { cfg.extensions.enabled = parse_bool(val, false); }
                else if key == "autoDiscover" { cfg.extensions.auto_discover = parse_bool(val, true); }
                else if key == "directory" {
                    copy_limited128(cfg.extensions.directory, val);
                    saw_ext_dir = true;
                }
            } else if subsec >= 101 && subsec <= 111 && indent > provider_indent && key == "enabled" {
                if subsec == 101 { cfg.extensions.providers.native_enabled = parse_bool(val, false); }
                else if subsec == 102 { cfg.extensions.providers.bukkit_enabled = parse_bool(val, false); }
                else if subsec == 103 { cfg.extensions.providers.fabric_enabled = parse_bool(val, false); }
                else if subsec == 104 { cfg.extensions.providers.forge_enabled = parse_bool(val, false); }
                else if subsec == 105 { cfg.extensions.providers.nukkit_enabled = parse_bool(val, false); }
                else if subsec == 106 { cfg.extensions.providers.pocketmine_enabled = parse_bool(val, false); }
                else if subsec == 107 { cfg.extensions.providers.dragonfly_enabled = parse_bool(val, false); }
                else if subsec == 108 { cfg.extensions.providers.endstone_enabled = parse_bool(val, false); }
                else if subsec == 109 { cfg.extensions.providers.levilamina_enabled = parse_bool(val, false); }
                else if subsec == 110 { cfg.extensions.providers.bedrock_addons_enabled = parse_bool(val, false); }
                else if subsec == 111 { cfg.extensions.providers.java_data_packs_enabled = parse_bool(val, false); }
            } else if subsec >= 100 && (subsec == 100 || indent <= provider_indent) {
                provider_indent = indent;
                if key == "native" {
                    subsec = 101;
                    if val.len > 0 { cfg.extensions.providers.native_enabled = parse_bool(val, false); }
                } else if key == "bukkit" {
                    subsec = 102;
                    if val.len > 0 { cfg.extensions.providers.bukkit_enabled = parse_bool(val, false); }
                } else if key == "fabric" {
                    subsec = 103;
                    if val.len > 0 { cfg.extensions.providers.fabric_enabled = parse_bool(val, false); }
                } else if key == "forge" {
                    subsec = 104;
                    if val.len > 0 { cfg.extensions.providers.forge_enabled = parse_bool(val, false); }
                } else if key == "nukkit" {
                    subsec = 105;
                    if val.len > 0 { cfg.extensions.providers.nukkit_enabled = parse_bool(val, false); }
                } else if key == "pocketmine" {
                    subsec = 106;
                    if val.len > 0 { cfg.extensions.providers.pocketmine_enabled = parse_bool(val, false); }
                } else if key == "dragonfly" {
                    subsec = 107;
                    if val.len > 0 { cfg.extensions.providers.dragonfly_enabled = parse_bool(val, false); }
                } else if key == "endstone" {
                    subsec = 108;
                    if val.len > 0 { cfg.extensions.providers.endstone_enabled = parse_bool(val, false); }
                } else if key == "levilamina" {
                    subsec = 109;
                    if val.len > 0 { cfg.extensions.providers.levilamina_enabled = parse_bool(val, false); }
                } else if key == "bedrockAddons" {
                    subsec = 110;
                    if val.len > 0 { cfg.extensions.providers.bedrock_addons_enabled = parse_bool(val, false); }
                } else if key == "javaDataPacks" {
                    subsec = 111;
                    if val.len > 0 { cfg.extensions.providers.java_data_packs_enabled = parse_bool(val, false); }
                } else {
                    subsec = 100;
                }
            }
        }
    }
    // ELM-01: bedrock-only server mode auto-defaults mechanics_mode and world.spawn_mode to "bedrock"
    // unless explicitly configured in YAML (env overrides below still win).
    if cfg.server_mode == SERVER_MODE_BEDROCK {
        if !saw_mechanics_mode { copy_limited(cfg.mechanics_mode, "bedrock"); }
        if !saw_spawn_mode { copy_limited(cfg.world.spawn_mode, "bedrock"); }
    }
    apply_env_overrides(cfg);
    return cfg;
}
