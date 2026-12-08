// Milestone 3 Bukkit/Spigot/Paper compatibility metadata parser, Universal
// Extension Manifest translator, and core event name <-> EventKind mapper.
//
// Public invariants:
// - Hard DAG rule: imports ONLY `std` and intra-package `plugin.types` (zero external `src/` deps).
// - Zero-heap fixed-capacity value structs; all parsers are total and panic-free.
// - `bukkit_event_name_to_kind` accepts both short names and FQCNs, returning -1 if unknown.
namespace plugin;

import std;
import plugin.types;

const MAX_BUKKIT_DEPENDS: i64 = MAX_EXT_DEPS;

const BUKKIT_DEFAULT_CAPS: u32 = CAP_COMMANDS
    | CAP_EVENTS
    | CAP_WORLD_READ
    | CAP_WORLD_WRITE
    | CAP_ENTITIES
    | CAP_INVENTORY
    | CAP_SCHEDULER;

// Canonical EventKind ordinals matching `src/plugin/plugin.goose`.
const BUKKIT_EV_SERVER_START:    i32 = 0;
const BUKKIT_EV_SERVER_STOP:     i32 = 1;
const BUKKIT_EV_PLAYER_JOIN:     i32 = 2;
const BUKKIT_EV_PLAYER_LEAVE:    i32 = 3;
const BUKKIT_EV_CHAT:            i32 = 4;
const BUKKIT_EV_PLAYER_MOVE:     i32 = 5;
const BUKKIT_EV_PLAYER_INTERACT: i32 = 6;
const BUKKIT_EV_BLOCK_BREAK:     i32 = 7;
const BUKKIT_EV_BLOCK_PLACE:     i32 = 8;
const BUKKIT_EV_PLAYER_ATTACK:   i32 = 9;
const BUKKIT_EV_ENTITY_DAMAGE:   i32 = 10;
const BUKKIT_EV_ENTITY_DEATH:    i32 = 11;
const BUKKIT_EV_PLAYER_COMMAND:  i32 = 12;
const BUKKIT_EV_CONTAINER_CLICK: i32 = 13;
const BUKKIT_EV_ITEM_DROP:       i32 = 14;
const BUKKIT_EV_ITEM_PICKUP:     i32 = 15;
const BUKKIT_EV_PLAYER_RESPAWN:  i32 = 16;

struct BukkitPluginMeta {
    name:            u8[..64]       = "",
    version:         u8[..32]       = "",
    main_class:      u8[..128]      = "",
    api_version:     u8[..16]       = "",
    is_paper_plugin: bool           = false,
    folia_supported: bool           = false,
    depend_count:    u8             = 0,
    depends:         u8[..64][..16] = [],
}

// ==================== Internal ASCII / YAML Helpers ====================

fn bk_ascii_lower(c: u8) -> u8 {
    return if c >= 'A' && c <= 'Z' { c + 32 } else { c };
}

fn bk_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if bk_ascii_lower(a[i]) != bk_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn bk_trim(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n') { a++; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n') { b--; }
    return s[a..b];
}

fn bk_strip_comment(line: const u8[:]) -> const u8[:] {
    var in_double = false;
    var in_single = false;
    var i: i64 = 0;
    while i < line.len {
        let c = line[i];
        if in_double {
            if c == '\\' && i + 1 < line.len { i += 2; continue; }
            if c == '"' { in_double = false; }
        } else if in_single {
            if c == '\'' && i + 1 < line.len && line[i + 1] == '\'' { i += 2; continue; }
            if c == '\'' { in_single = false; }
        } else if c == '"' {
            in_double = true;
        } else if c == '\'' {
            in_single = true;
        } else if c == '#' && (i == 0 || line[i - 1] == ' ' || line[i - 1] == '\t') {
            return line[..i];
        }
        i++;
    }
    return line;
}

fn bk_is_doc_marker(t: const u8[:]) -> bool {
    return t.len == 3 && (
        (t[0] == '-' && t[1] == '-' && t[2] == '-')
        || (t[0] == '.' && t[1] == '.' && t[2] == '.')
    );
}

fn bk_unquote(s: const u8[:]) -> const u8[:] {
    let t = bk_trim(s);
    if t.len >= 2 && ((t[0] == '"' && t[t.len - 1] == '"') || (t[0] == '\'' && t[t.len - 1] == '\'')) {
        return bk_trim(t[1..t.len - 1]);
    }
    return t;
}

fn bk_copy_16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}

fn bk_parse_bool(val: const u8[:]) -> bool {
    let v = bk_unquote(val);
    return bk_eq_ci(v, "true") || bk_eq_ci(v, "yes") || bk_eq_ci(v, "1");
}

fn bk_push_depend(out: BukkitPluginMeta&, raw: const u8[:]) {
    let dep = bk_unquote(raw);
    if dep.len == 0 || out.depends.len >= MAX_BUKKIT_DEPENDS { return; }
    var entry: u8[..64] = "";
    copy_ext_64(entry, dep);
    out.depends.push(entry);
    out.depend_count = out.depends.len as u8;
}

fn bk_parse_inline_list(out: BukkitPluginMeta&, val: const u8[:]) {
    let t = bk_trim(val);
    if t.len == 0 { return; }
    if t[0] == '[' {
        if t.len < 2 || t[t.len - 1] != ']' { return; }
        let inner = t[1..t.len - 1];
        var start: i64 = 0;
        var in_single = false;
        var in_double = false;
        var i: i64 = 0;
        while i <= inner.len {
            if i == inner.len || (inner[i] == ',' && !in_single && !in_double) {
                bk_push_depend(out, inner[start..i]);
                start = i + 1;
            } else {
                let c = inner[i];
                if in_double {
                    if c == '\\' && i + 1 < inner.len { i++; }
                    else if c == '"' { in_double = false; }
                } else if in_single {
                    if c == '\'' && i + 1 < inner.len && inner[i + 1] == '\'' { i++; }
                    else if c == '\'' { in_single = false; }
                } else if c == '"' { in_double = true; }
                else if c == '\'' { in_single = true; }
            }
            i++;
        }
        return;
    }
    bk_push_depend(out, t);
}

fn bk_normalize_id(dst: u8[..64]&, src: const u8[:]) -> bool {
    dst.clear();
    var prev_dot = false;
    for i in src.len {
        if dst.len >= MAX_EXT_ID_LEN { break; }
        let c = bk_ascii_lower(src[i]);
        let is_alnum = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
        if is_alnum {
            dst.push(c);
            prev_dot = false;
        } else if dst.len > 0 {
            if c == '.' {
                if !prev_dot {
                    dst.push('.');
                    prev_dot = true;
                }
            } else if c == '_' || c == '-' || c == ' ' {
                dst.push(if c == ' ' { '-' } else { c });
                prev_dot = false;
            }
        }
    }
    while dst.len > 0 && (dst[dst.len - 1] == '.' || dst[dst.len - 1] == '-' || dst[dst.len - 1] == '_') {
        let _ = dst.pop();
    }
    return dst.len > 0;
}

// ==================== plugin.yml / paper-plugin.yml Parser ====================

fn parse_bukkit_plugin_yml(text: const u8[:], is_paper: bool, out: BukkitPluginMeta&) -> bool {
    out.name.clear();
    out.version.clear();
    out.main_class.clear();
    out.api_version.clear();
    out.is_paper_plugin = is_paper;
    out.folia_supported = false;
    out.depend_count = 0;
    out.depends.clear();

    var in_depend_list = false;
    var pos: i64 = 0;
    while pos < text.len {
        var line_end = pos;
        while line_end < text.len && text[line_end] != '\n' { line_end++; }
        let raw_line = text[pos..line_end];
        pos = if line_end < text.len { line_end + 1 } else { text.len };

        let clean = bk_strip_comment(raw_line);
        let trimmed = bk_trim(clean);
        if trimmed.len == 0 { continue; }

        var indent: i64 = 0;
        while indent < clean.len && (clean[indent] == ' ' || clean[indent] == '\t') { indent++; }

        if bk_is_doc_marker(trimmed) {
            in_depend_list = false;
            continue;
        }

        if in_depend_list {
            if trimmed.len >= 2 && trimmed[0] == '-' && (trimmed[1] == ' ' || trimmed[1] == '\t') {
                bk_push_depend(out, trimmed[2..]);
                continue;
            }
            if trimmed.len == 1 && trimmed[0] == '-' {
                continue;
            }
            if indent == 0 {
                in_depend_list = false;
            } else {
                continue;
            }
        }

        if indent != 0 { continue; }

        var colon: i64 = -1;
        for i in trimmed.len {
            if trimmed[i] == ':' {
                colon = i;
                break;
            }
        }
        if colon <= 0 { continue; }

        let key = bk_trim(trimmed[..colon]);
        let val = bk_trim(trimmed[colon + 1..]);

        if bk_eq_ci(key, "name") {
            copy_ext_64(out.name, bk_unquote(val));
        } else if bk_eq_ci(key, "version") {
            copy_ext_32(out.version, bk_unquote(val));
        } else if bk_eq_ci(key, "main") {
            copy_ext_128(out.main_class, bk_unquote(val));
        } else if bk_eq_ci(key, "api-version") {
            bk_copy_16(out.api_version, bk_unquote(val));
        } else if bk_eq_ci(key, "folia-supported") {
            out.folia_supported = bk_parse_bool(val);
        } else if bk_eq_ci(key, "depend") {
            if val.len == 0 {
                in_depend_list = true;
            } else {
                bk_parse_inline_list(out, val);
            }
        }
    }

    return out.name.len > 0 && out.version.len > 0 && out.main_class.len > 0;
}

// ==================== Universal Extension Manifest Translation ====================

fn bukkit_meta_to_manifest(meta: BukkitPluginMeta&, out: ExtensionManifest&) -> bool {
    if bk_trim(meta.name).len == 0 || bk_trim(meta.version).len == 0 || bk_trim(meta.main_class).len == 0 {
        return false;
    }

    out.id.clear();
    out.name.clear();
    out.version.clear();
    out.api_version.clear();
    out.provider = PROVIDER_BUKKIT;
    out.capabilities = BUKKIT_DEFAULT_CAPS;
    out.deps.clear();
    out.dep_count = 0;
    out.conflicts.clear();
    out.conflict_count = 0;

    if !bk_normalize_id(out.id, meta.name) {
        return false;
    }
    copy_ext_64(out.name, meta.name);
    copy_ext_32(out.version, meta.version);
    copy_ext_32(out.api_version, meta.api_version);

    let limit: i64 = if meta.depend_count < meta.depends.len {
        meta.depend_count
    } else {
        meta.depends.len
    };
    for i in limit {
        if out.dep_count >= MAX_EXT_DEPS { break; }
        var spec = DependencySpec {};
        if bk_normalize_id(spec.id, meta.depends[i]) {
            spec.optional = false;
            out.deps.push(spec);
            out.dep_count++;
        }
    }

    return true;
}

// ==================== Bukkit / Paper Event Translation ====================

fn bk_event_short_name(name: const u8[:]) -> const u8[:] {
    let t = bk_trim(name);
    var start: i64 = 0;
    for i in t.len {
        if t[i] == '.' { start = i + 1; }
    }
    return t[start..];
}

fn bukkit_event_name_to_kind(name: const u8[:]) -> i32 {
    let s = bk_event_short_name(name);
    if s.len == 0 { return -1; }
    if bk_eq_ci(s, "ServerLoadEvent") || bk_eq_ci(s, "PluginEnableEvent") { return BUKKIT_EV_SERVER_START; }
    if bk_eq_ci(s, "PluginDisableEvent") { return BUKKIT_EV_SERVER_STOP; }
    if bk_eq_ci(s, "PlayerJoinEvent") { return BUKKIT_EV_PLAYER_JOIN; }
    if bk_eq_ci(s, "PlayerQuitEvent") || bk_eq_ci(s, "PlayerKickEvent") { return BUKKIT_EV_PLAYER_LEAVE; }
    if bk_eq_ci(s, "AsyncPlayerChatEvent") || bk_eq_ci(s, "AsyncChatEvent") || bk_eq_ci(s, "PlayerChatEvent") { return BUKKIT_EV_CHAT; }
    if bk_eq_ci(s, "PlayerMoveEvent") || bk_eq_ci(s, "PlayerTeleportEvent") { return BUKKIT_EV_PLAYER_MOVE; }
    if bk_eq_ci(s, "PlayerInteractEvent") || bk_eq_ci(s, "PlayerInteractEntityEvent") { return BUKKIT_EV_PLAYER_INTERACT; }
    if bk_eq_ci(s, "BlockBreakEvent") { return BUKKIT_EV_BLOCK_BREAK; }
    if bk_eq_ci(s, "BlockPlaceEvent") { return BUKKIT_EV_BLOCK_PLACE; }
    if bk_eq_ci(s, "EntityDamageByEntityEvent") { return BUKKIT_EV_PLAYER_ATTACK; }
    if bk_eq_ci(s, "EntityDamageEvent") { return BUKKIT_EV_ENTITY_DAMAGE; }
    if bk_eq_ci(s, "EntityDeathEvent") || bk_eq_ci(s, "PlayerDeathEvent") { return BUKKIT_EV_ENTITY_DEATH; }
    if bk_eq_ci(s, "PlayerCommandPreprocessEvent") || bk_eq_ci(s, "ServerCommandEvent") { return BUKKIT_EV_PLAYER_COMMAND; }
    if bk_eq_ci(s, "InventoryClickEvent") { return BUKKIT_EV_CONTAINER_CLICK; }
    if bk_eq_ci(s, "PlayerDropItemEvent") { return BUKKIT_EV_ITEM_DROP; }
    if bk_eq_ci(s, "EntityPickupItemEvent") || bk_eq_ci(s, "PlayerPickupItemEvent") { return BUKKIT_EV_ITEM_PICKUP; }
    if bk_eq_ci(s, "PlayerRespawnEvent") { return BUKKIT_EV_PLAYER_RESPAWN; }
    return -1;
}

fn event_kind_to_bukkit_name(kind: i32) -> const u8[:] {
    if kind == BUKKIT_EV_SERVER_START { return "ServerLoadEvent"; }
    if kind == BUKKIT_EV_SERVER_STOP { return "PluginDisableEvent"; }
    if kind == BUKKIT_EV_PLAYER_JOIN { return "PlayerJoinEvent"; }
    if kind == BUKKIT_EV_PLAYER_LEAVE { return "PlayerQuitEvent"; }
    if kind == BUKKIT_EV_CHAT { return "AsyncPlayerChatEvent"; }
    if kind == BUKKIT_EV_PLAYER_MOVE { return "PlayerMoveEvent"; }
    if kind == BUKKIT_EV_PLAYER_INTERACT { return "PlayerInteractEvent"; }
    if kind == BUKKIT_EV_BLOCK_BREAK { return "BlockBreakEvent"; }
    if kind == BUKKIT_EV_BLOCK_PLACE { return "BlockPlaceEvent"; }
    if kind == BUKKIT_EV_PLAYER_ATTACK { return "EntityDamageByEntityEvent"; }
    if kind == BUKKIT_EV_ENTITY_DAMAGE { return "EntityDamageEvent"; }
    if kind == BUKKIT_EV_ENTITY_DEATH { return "EntityDeathEvent"; }
    if kind == BUKKIT_EV_PLAYER_COMMAND { return "PlayerCommandPreprocessEvent"; }
    if kind == BUKKIT_EV_CONTAINER_CLICK { return "InventoryClickEvent"; }
    if kind == BUKKIT_EV_ITEM_DROP { return "PlayerDropItemEvent"; }
    if kind == BUKKIT_EV_ITEM_PICKUP { return "EntityPickupItemEvent"; }
    if kind == BUKKIT_EV_PLAYER_RESPAWN { return "PlayerRespawnEvent"; }
    return "";
}
