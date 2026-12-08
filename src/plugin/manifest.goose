// Extension ID validation, provider filename detection, total key-value manifest parser,
// and semantic manifest validator.
//
// Public invariants:
// - Hard DAG rule: imports ONLY `std` and intra-package `plugin.types` (zero external `src/` deps).
// - All parsers are total and panic-free on arbitrary or malformed UTF-8/binary input.
// - `is_valid_ext_id` enforces lowercase `[a-z0-9._-]`, non-empty, <=63 bytes, no path traversal.
namespace plugin;

import std;
import plugin.types;

// ==================== ASCII String Helpers ====================

fn ext_ascii_lower(c: u8) -> u8 {
    return if c >= 'A' && c <= 'Z' { c + 32 } else { c };
}

fn ext_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if ext_ascii_lower(a[i]) != ext_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn ext_ends_with_ci(s: const u8[:], suffix: const u8[:]) -> bool {
    if s.len < suffix.len { return false; }
    return ext_eq_ci(s[s.len - suffix.len..], suffix);
}

fn ext_trim(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n') { a++; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n') { b--; }
    return s[a..b];
}

fn ext_strip_comment(line: const u8[:]) -> const u8[:] {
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

fn ext_unquote(s: const u8[:]) -> const u8[:] {
    let t = ext_trim(s);
    if t.len >= 2 && ((t[0] == '"' && t[t.len - 1] == '"') || (t[0] == '\'' && t[t.len - 1] == '\'')) {
        return t[1..t.len - 1];
    }
    return t;
}

// ==================== Extension ID Validation ====================

fn is_valid_ext_id(id: const u8[:]) -> bool {
    if id.len == 0 || id.len > MAX_EXT_ID_LEN { return false; }
    let first = id[0];
    if !((first >= 'a' && first <= 'z') || (first >= '0' && first <= '9')) {
        return false;
    }
    for i in id.len {
        let c = id[i];
        let ok = (c >= 'a' && c <= 'z')
            || (c >= '0' && c <= '9')
            || c == '.'
            || c == '_'
            || c == '-';
        if !ok { return false; }
        if c == '.' && i + 1 < id.len && id[i + 1] == '.' {
            return false;
        }
    }
    return true;
}

// ==================== Provider Detection ====================

fn detect_provider_from_filename(filename: const u8[:]) -> u8 {
    let trimmed = ext_trim(filename);
    if trimmed.len == 0 { return PROVIDER_UNKNOWN; }

    var base_start: i64 = 0;
    for i in trimmed.len {
        if trimmed[i] == '/' || trimmed[i] == '\\' {
            base_start = i + 1;
        }
    }
    let base = trimmed[base_start..];
    if base.len == 0 { return PROVIDER_UNKNOWN; }

    if ext_eq_ci(base, "extension.yml")
        || ext_eq_ci(base, "extension.yaml")
        || ext_eq_ci(base, "livingworld.ext.json")
        || ext_eq_ci(base, "lw_plugin.json") {
        return PROVIDER_NATIVE;
    }
    if ext_eq_ci(base, "plugin.yml")
        || ext_eq_ci(base, "paper-plugin.yml")
        || ext_eq_ci(base, "sponge_plugins.json") {
        return PROVIDER_BUKKIT;
    }
    if ext_eq_ci(base, "fabric.mod.json") || ext_eq_ci(base, "quilt.mod.json") {
        return PROVIDER_FABRIC;
    }
    if ext_eq_ci(base, "mods.toml") || ext_eq_ci(base, "neoforge.mods.toml") {
        return PROVIDER_FORGE;
    }
    if ext_eq_ci(base, "pack.mcmeta") {
        return PROVIDER_JAVA_DATAPACK;
    }
    if ext_eq_ci(base, "nukkit.yml") {
        return PROVIDER_NUKKIT;
    }
    if ext_eq_ci(base, "dragonfly.toml") {
        return PROVIDER_DRAGONFLY;
    }
    if ext_eq_ci(base, "manifest.json") {
        return PROVIDER_BEDROCK_ADDON;
    }
    if ext_eq_ci(base, "pocketmine.yml") || (base.len > 5 && ext_ends_with_ci(base, ".phar")) {
        return PROVIDER_POCKETMINE;
    }
    if (base.len > 7 && ext_ends_with_ci(base, ".mcpack"))
        || (base.len > 8 && ext_ends_with_ci(base, ".mcaddon")) {
        return PROVIDER_BEDROCK_ADDON;
    }
    return PROVIDER_UNKNOWN;
}

// ==================== Provider & Capability Token Parsers ====================

fn parse_provider_token(val: const u8[:]) -> u8 {
    let t = ext_unquote(val);
    if ext_eq_ci(t, "native") { return PROVIDER_NATIVE; }
    if ext_eq_ci(t, "bukkit") || ext_eq_ci(t, "paper") || ext_eq_ci(t, "spigot") { return PROVIDER_BUKKIT; }
    if ext_eq_ci(t, "fabric") { return PROVIDER_FABRIC; }
    if ext_eq_ci(t, "forge") || ext_eq_ci(t, "neoforge") { return PROVIDER_FORGE; }
    if ext_eq_ci(t, "nukkit") { return PROVIDER_NUKKIT; }
    if ext_eq_ci(t, "pocketmine") || ext_eq_ci(t, "pmmp") { return PROVIDER_POCKETMINE; }
    if ext_eq_ci(t, "dragonfly") { return PROVIDER_DRAGONFLY; }
    if ext_eq_ci(t, "endstone") { return PROVIDER_ENDSTONE; }
    if ext_eq_ci(t, "levilamina") { return PROVIDER_LEVILAMINA; }
    if ext_eq_ci(t, "bedrock_addon") || ext_eq_ci(t, "bedrock-addon") { return PROVIDER_BEDROCK_ADDON; }
    if ext_eq_ci(t, "java_datapack") || ext_eq_ci(t, "java-datapack") || ext_eq_ci(t, "datapack") {
        return PROVIDER_JAVA_DATAPACK;
    }
    return PROVIDER_UNKNOWN;
}

fn parse_capability_token(tok: const u8[:]) -> u32 {
    let t = ext_unquote(tok);
    if ext_eq_ci(t, "commands") { return CAP_COMMANDS; }
    if ext_eq_ci(t, "events") { return CAP_EVENTS; }
    if ext_eq_ci(t, "world_read") || ext_eq_ci(t, "world.read") { return CAP_WORLD_READ; }
    if ext_eq_ci(t, "world_write") || ext_eq_ci(t, "world.write") { return CAP_WORLD_WRITE; }
    if ext_eq_ci(t, "entities") { return CAP_ENTITIES; }
    if ext_eq_ci(t, "inventory") { return CAP_INVENTORY; }
    if ext_eq_ci(t, "packets") { return CAP_PACKETS; }
    if ext_eq_ci(t, "custom_content") || ext_eq_ci(t, "custom.content") { return CAP_CUSTOM_CONTENT; }
    if ext_eq_ci(t, "filesystem") { return CAP_FILESYSTEM; }
    if ext_eq_ci(t, "network") { return CAP_NETWORK; }
    if ext_eq_ci(t, "scheduler") { return CAP_SCHEDULER; }
    return 0;
}

fn ext_bytes_exact_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn add_manifest_dep(out: ExtensionManifest&, dep_id: const u8[:], optional: bool) -> bool {
    let clean = ext_unquote(dep_id);
    if clean.len == 0 || clean.len > MAX_EXT_ID_LEN { return false; }
    for i in out.deps.len {
        if ext_bytes_exact_eq(out.deps[i].id, clean) {
            if !optional { out.deps[i].optional = false; }
            return true;
        }
    }
    if out.deps.len >= MAX_EXT_DEPS { return false; }
    var spec = DependencySpec { optional: optional };
    copy_ext_64(spec.id, clean);
    out.deps.push(spec);
    out.dep_count = out.deps.len as u8;
    return true;
}

fn add_manifest_conflict(out: ExtensionManifest&, conflict_id: const u8[:]) -> bool {
    let clean = ext_unquote(conflict_id);
    if clean.len == 0 || clean.len > MAX_EXT_ID_LEN { return false; }
    for i in out.conflicts.len {
        if ext_bytes_exact_eq(out.conflicts[i], clean) { return true; }
    }
    if out.conflicts.len >= MAX_EXT_CONFLICTS { return false; }
    var buf: u8[..64] = "";
    copy_ext_64(buf, clean);
    out.conflicts.push(buf);
    out.conflict_count = out.conflicts.len as u8;
    return true;
}

fn apply_list_value(out: ExtensionManifest&, mode: i32, raw_val: const u8[:]) -> bool {
    var inner = ext_trim(raw_val);
    if inner.len >= 2 && inner[0] == '[' && inner[inner.len - 1] == ']' {
        inner = ext_trim(inner[1..inner.len - 1]);
    }
    if inner.len == 0 { return true; }

    var all_ok = true;
    var in_single = false;
    var in_double = false;
    var start: i64 = 0;
    for i in inner.len + 1 {
        var split = i == inner.len;
        if !split {
            let c = inner[i];
            if c == '"' && !in_single { in_double = !in_double; }
            else if c == '\'' && !in_double { in_single = !in_single; }
            else if c == ',' && !in_single && !in_double { split = true; }
        }
        if split {
            let item = ext_trim(inner[start..i]);
            start = i + 1;
            if item.len == 0 { continue; }
            if mode == 1 {
                let cap_bit = parse_capability_token(item);
                if cap_bit == 0 {
                    out.capabilities |= 0x80000000;
                    all_ok = false;
                } else {
                    out.capabilities |= cap_bit;
                }
            } else if mode == 2 {
                if !add_manifest_dep(out, item, false) { all_ok = false; }
            } else if mode == 3 {
                if !add_manifest_dep(out, item, true) { all_ok = false; }
            } else if mode == 4 {
                if !add_manifest_conflict(out, item) { all_ok = false; }
            }
        }
    }
    return all_ok;
}

// ==================== Key-Value Manifest Parser ====================

fn parse_extension_manifest_kv(text: const u8[:], out: ExtensionManifest&) -> bool {
    out = ExtensionManifest {};
    var saw_kv = false;
    var had_error = false;
    // Active YAML list section: 0=none, 1=capabilities, 2=depends, 3=softDepends, 4=conflicts
    var list_mode: i32 = 0;
    var pos:       i64 = 0;

    while pos < text.len {
        var end = pos;
        while end < text.len && text[end] != '\n' { end++; }
        let raw_line = ext_strip_comment(text[pos..end]);
        pos = end + 1;

        let line = ext_trim(raw_line);
        if line.len == 0 { continue; }

        if list_mode != 0 && line.len >= 2 && line[0] == '-' && (line[1] == ' ' || line[1] == '\t') {
            if !apply_list_value(out, list_mode, line[2..]) { had_error = true; }
            continue;
        }

        var colon: i64 = -1;
        for i in line.len {
            if line[i] == ':' {
                colon = i;
                break;
            }
        }
        if colon <= 0 {
            list_mode = 0;
            continue;
        }

        let key = ext_trim(line[..colon]);
        let val = ext_trim(line[colon + 1..]);
        list_mode = 0;

        if ext_eq_ci(key, "id") {
            let unq_id = ext_unquote(val);
            if unq_id.len > MAX_EXT_ID_LEN { had_error = true; }
            copy_ext_64(out.id, unq_id);
            saw_kv = true;
        } else if ext_eq_ci(key, "name") {
            copy_ext_64(out.name, ext_unquote(val));
            saw_kv = true;
        } else if ext_eq_ci(key, "version") {
            copy_ext_32(out.version, ext_unquote(val));
            saw_kv = true;
        } else if ext_eq_ci(key, "apiVersion") || ext_eq_ci(key, "api_version") {
            copy_ext_32(out.api_version, ext_unquote(val));
            saw_kv = true;
        } else if ext_eq_ci(key, "provider") {
            out.provider = parse_provider_token(val);
            if out.provider == PROVIDER_UNKNOWN { had_error = true; }
            saw_kv = true;
        } else if ext_eq_ci(key, "capabilities") {
            list_mode = 1;
            if !apply_list_value(out, 1, val) { had_error = true; }
            saw_kv = true;
        } else if ext_eq_ci(key, "depends") || ext_eq_ci(key, "depend") {
            list_mode = 2;
            if !apply_list_value(out, 2, val) { had_error = true; }
            saw_kv = true;
        } else if ext_eq_ci(key, "softDepends") || ext_eq_ci(key, "soft_depends") || ext_eq_ci(key, "softdepend") {
            list_mode = 3;
            if !apply_list_value(out, 3, val) { had_error = true; }
            saw_kv = true;
        } else if ext_eq_ci(key, "conflicts") {
            list_mode = 4;
            if !apply_list_value(out, 4, val) { had_error = true; }
            saw_kv = true;
        }
    }

    return saw_kv && !had_error;
}

// ==================== Semantic Manifest Validator ====================

fn validate_manifest(m: ExtensionManifest&, err_out: u8[..128]&) -> bool {
    err_out.clear();
    if !is_valid_ext_id(m.id) {
        copy_ext_128(err_out, "invalid or missing extension id");
        return false;
    }
    if m.name.len == 0 {
        copy_ext_128(err_out, "missing extension name");
        return false;
    }
    if m.version.len == 0 {
        copy_ext_128(err_out, "missing extension version");
        return false;
    }
    if m.provider > PROVIDER_JAVA_DATAPACK {
        copy_ext_128(err_out, "unknown extension provider");
        return false;
    }
    if (m.capabilities & (~CAP_ALL_MASK)) != 0 {
        copy_ext_128(err_out, "unknown capability bits");
        return false;
    }
    if m.deps.len > MAX_EXT_DEPS || m.dep_count != m.deps.len {
        copy_ext_128(err_out, "dependency count mismatch or overflow");
        return false;
    }
    for i in m.deps.len {
        if !is_valid_ext_id(m.deps[i].id) {
            copy_ext_128(err_out, "invalid dependency id");
            return false;
        }
        if m.deps[i].id == m.id {
            copy_ext_128(err_out, "extension cannot depend on itself");
            return false;
        }
    }
    if m.conflicts.len > MAX_EXT_CONFLICTS || m.conflict_count != m.conflicts.len {
        copy_ext_128(err_out, "conflict count mismatch or overflow");
        return false;
    }
    for i in m.conflicts.len {
        if !is_valid_ext_id(m.conflicts[i]) {
            copy_ext_128(err_out, "invalid conflict id");
            return false;
        }
        if m.conflicts[i] == m.id {
            copy_ext_128(err_out, "extension cannot conflict with itself");
            return false;
        }
        for j in m.deps.len {
            if !m.deps[j].optional && m.deps[j].id == m.conflicts[i] {
                copy_ext_128(err_out, "required dependency also in conflicts");
                return false;
            }
        }
    }
    return true;
}
