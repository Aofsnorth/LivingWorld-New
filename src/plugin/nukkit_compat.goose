// Milestone 5 Nukkit / Cloudburst / PowerNukkitX compatibility metadata parser,
// Universal Extension Manifest translator, and core event name <-> EventKind mapper.
// Hard DAG rule: imports ONLY `std` and intra-package `plugin.types` (zero external `src/` deps).
namespace plugin;

import std;
import plugin.types;

const MAX_NUKKIT_DEPENDS:    i64 = MAX_EXT_DEPS;
const NUKKIT_LOAD_POSTWORLD: u8  = 0;
const NUKKIT_LOAD_STARTUP:   u8  = 1;
const NUKKIT_DEFAULT_CAPS:   u32 = CAP_COMMANDS | CAP_EVENTS | CAP_WORLD_READ | CAP_WORLD_WRITE
    | CAP_ENTITIES | CAP_INVENTORY | CAP_SCHEDULER;

// Canonical EventKind ordinals matching `src/plugin/plugin.goose` (0..16).
const NUKKIT_EV_SERVER_START:    i32 = 0;
const NUKKIT_EV_SERVER_STOP:     i32 = 1;
const NUKKIT_EV_PLAYER_JOIN:     i32 = 2;
const NUKKIT_EV_PLAYER_LEAVE:    i32 = 3;
const NUKKIT_EV_CHAT:            i32 = 4;
const NUKKIT_EV_PLAYER_MOVE:     i32 = 5;
const NUKKIT_EV_PLAYER_INTERACT: i32 = 6;
const NUKKIT_EV_BLOCK_BREAK:     i32 = 7;
const NUKKIT_EV_BLOCK_PLACE:     i32 = 8;
const NUKKIT_EV_PLAYER_ATTACK:   i32 = 9;
const NUKKIT_EV_ENTITY_DAMAGE:   i32 = 10;
const NUKKIT_EV_ENTITY_DEATH:    i32 = 11;
const NUKKIT_EV_PLAYER_COMMAND:  i32 = 12;
const NUKKIT_EV_CONTAINER_CLICK: i32 = 13;
const NUKKIT_EV_ITEM_DROP:       i32 = 14;
const NUKKIT_EV_ITEM_PICKUP:     i32 = 15;
const NUKKIT_EV_PLAYER_RESPAWN:  i32 = 16;

struct NukkitPluginMeta {
    name:         u8[..64]       = "",
    version:      u8[..32]       = "",
    main_class:   u8[..128]      = "",
    api_version:  u8[..16]       = "",
    load_order:   u8             = NUKKIT_LOAD_POSTWORLD,
    depend_count: u8             = 0,
    depends:      u8[..64][..16] = [],
}

fn nk_ascii_lower(c: u8) -> u8 {
    return if c >= 'A' && c <= 'Z' { c + 32 } else { c };
}

fn nk_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if nk_ascii_lower(a[i]) != nk_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn nk_trim(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n') { a++; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n') { b--; }
    return s[a..b];
}

fn nk_unquote(s: const u8[:]) -> const u8[:] {
    let t = nk_trim(s);
    if t.len >= 2 && ((t[0] == '"' && t[t.len - 1] == '"') || (t[0] == '\'' && t[t.len - 1] == '\'')) {
        return t[1..t.len - 1];
    }
    return t;
}

fn nk_strip_comment(line: const u8[:]) -> const u8[:] {
    var in_s = false;
    var in_d = false;
    var i: i64 = 0;
    while i < line.len {
        let c = line[i];
        if in_d {
            if c == '\\' && i + 1 < line.len { i += 2; continue; }
            if c == '"' { in_d = false; }
        } else if in_s {
            if c == '\'' && i + 1 < line.len && line[i + 1] == '\'' { i += 2; continue; }
            if c == '\'' { in_s = false; }
        } else if c == '\'' {
            in_s = true;
        } else if c == '"' {
            in_d = true;
        } else if c == '#' && (i == 0 || line[i - 1] == ' ' || line[i - 1] == '\t') {
            return line[..i];
        }
        i++;
    }
    return line;
}

fn nk_is_doc_marker(t: const u8[:]) -> bool {
    return t.len == 3 && (
        (t[0] == '-' && t[1] == '-' && t[2] == '-')
        || (t[0] == '.' && t[1] == '.' && t[2] == '.')
    );
}

fn nk_is_list_item(t: const u8[:]) -> bool {
    return t.len >= 2 && t[0] == '-' && (t[1] == ' ' || t[1] == '\t');
}

fn nk_copy_16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}

fn nk_normalize_id(dst: u8[..64]&, src: const u8[:]) -> bool {
    dst.clear();
    for i in src.len {
        if dst.len >= MAX_EXT_ID_LEN { break; }
        let c = nk_ascii_lower(src[i]);
        if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-' {
            dst.push(c);
        } else if (c == ' ' || c == '.') && dst.len > 0 && dst[dst.len - 1] != '_' {
            dst.push('_');
        }
    }
    while dst.len > 0 && dst[dst.len - 1] == '_' { dst.pop(); }
    return dst.len > 0;
}

fn nk_push_depend(out: NukkitPluginMeta&, raw: const u8[:]) {
    if out.depends.len >= MAX_NUKKIT_DEPENDS { return; }
    let item = nk_unquote(raw);
    if item.len == 0 { return; }
    var buf: u8[..64] = "";
    copy_ext_64(buf, item);
    out.depends.push(buf);
    out.depend_count = out.depends.len as u8;
}

fn nk_parse_inline_depends(out: NukkitPluginMeta&, raw: const u8[:]) {
    let t = nk_trim(raw);
    if t.len == 0 { return; }
    if t[0] == '[' {
        if t.len < 2 || t[t.len - 1] != ']' { return; }
        let inner = t[1..t.len - 1];
        var start: i64 = 0;
        var in_s = false;
        var in_d = false;
        var i: i64 = 0;
        while i <= inner.len {
            if i == inner.len || (inner[i] == ',' && !in_s && !in_d) {
                nk_push_depend(out, inner[start..i]);
                start = i + 1;
            } else {
                let c = inner[i];
                if in_d {
                    if c == '\\' && i + 1 < inner.len { i++; }
                    else if c == '"' { in_d = false; }
                } else if in_s {
                    if c == '\'' && i + 1 < inner.len && inner[i + 1] == '\'' { i++; }
                    else if c == '\'' { in_s = false; }
                } else if c == '"' { in_d = true; }
                else if c == '\'' { in_s = true; }
            }
            i++;
        }
        return;
    }
    nk_push_depend(out, t);
}

fn nk_extract_first_api(raw: const u8[:]) -> const u8[:] {
    let t = nk_trim(raw);
    if t.len == 0 { return ""; }
    if t[0] == '[' {
        if t.len < 2 || t[t.len - 1] != ']' { return ""; }
        let inner = t[1..t.len - 1];
        var comma: i64 = inner.len;
        for i in inner.len {
            if inner[i] == ',' { comma = i; break; }
        }
        return nk_unquote(inner[..comma]);
    }
    return nk_unquote(t);
}

fn parse_nukkit_plugin_yml(text: const u8[:], out: NukkitPluginMeta&) -> bool {
    out.name.clear();
    out.version.clear();
    out.main_class.clear();
    out.api_version.clear();
    out.load_order = NUKKIT_LOAD_POSTWORLD;
    out.depend_count = 0;
    out.depends.clear();

    var in_depend_list = false;
    var in_api_list = false;
    var pos: i64 = 0;
    while pos < text.len {
        var line_end = pos;
        while line_end < text.len && text[line_end] != '\n' { line_end++; }
        let raw_line = text[pos..line_end];
        pos = if line_end < text.len { line_end + 1 } else { text.len };

        let clean = nk_strip_comment(raw_line);
        let trimmed = nk_trim(clean);
        if trimmed.len == 0 { continue; }

        var indent: i64 = 0;
        while indent < clean.len && (clean[indent] == ' ' || clean[indent] == '\t') { indent++; }

        if nk_is_doc_marker(trimmed) {
            in_depend_list = false;
            in_api_list = false;
            continue;
        }

        if in_depend_list {
            if nk_is_list_item(trimmed) { nk_push_depend(out, trimmed[2..]); continue; }
            if trimmed.len == 1 && trimmed[0] == '-' { continue; }
            if indent == 0 { in_depend_list = false; } else { continue; }
        }
        if in_api_list {
            if nk_is_list_item(trimmed) {
                if out.api_version.len == 0 { nk_copy_16(out.api_version, nk_unquote(trimmed[2..])); }
                continue;
            }
            if trimmed.len == 1 && trimmed[0] == '-' { continue; }
            if indent == 0 { in_api_list = false; } else { continue; }
        }
        if indent != 0 { continue; }

        var colon: i64 = -1;
        for i in trimmed.len {
            if trimmed[i] == ':' { colon = i; break; }
        }
        if colon <= 0 { continue; }

        let key = nk_trim(trimmed[..colon]);
        let val = nk_trim(trimmed[colon + 1..]);

        if nk_eq_ci(key, "name") {
            copy_ext_64(out.name, nk_unquote(val));
        } else if nk_eq_ci(key, "version") {
            copy_ext_32(out.version, nk_unquote(val));
        } else if nk_eq_ci(key, "main") {
            copy_ext_128(out.main_class, nk_unquote(val));
        } else if nk_eq_ci(key, "api") || nk_eq_ci(key, "api-version") {
            if val.len == 0 { in_api_list = true; }
            else { nk_copy_16(out.api_version, nk_extract_first_api(val)); }
        } else if nk_eq_ci(key, "load") {
            let lv = nk_unquote(val);
            out.load_order = if nk_eq_ci(lv, "STARTUP") { NUKKIT_LOAD_STARTUP } else { NUKKIT_LOAD_POSTWORLD };
        } else if nk_eq_ci(key, "depend") {
            if val.len == 0 { in_depend_list = true; }
            else { nk_parse_inline_depends(out, val); }
        }
    }
    return out.name.len > 0 && out.version.len > 0 && out.main_class.len > 0;
}

fn nukkit_meta_to_manifest(meta: NukkitPluginMeta&, out: ExtensionManifest&) -> bool {
    if meta.name.len == 0 || meta.version.len == 0 || meta.main_class.len == 0 { return false; }

    out.id.clear();
    out.name.clear();
    out.version.clear();
    out.api_version.clear();
    out.provider = PROVIDER_NUKKIT;
    out.capabilities = NUKKIT_DEFAULT_CAPS;
    out.deps.clear();
    out.dep_count = 0;
    out.conflicts.clear();
    out.conflict_count = 0;

    if !nk_normalize_id(out.id, meta.name) { return false; }
    copy_ext_64(out.name, meta.name);
    copy_ext_32(out.version, meta.version);
    copy_ext_32(out.api_version, meta.api_version);

    let limit: i64 = if meta.depend_count < meta.depends.len { meta.depend_count } else { meta.depends.len };
    for i in limit {
        if out.deps.len >= MAX_EXT_DEPS { break; }
        var dep = DependencySpec { optional: false };
        if nk_normalize_id(dep.id, meta.depends[i]) {
            out.deps.push(dep);
            out.dep_count = out.deps.len as u8;
        }
    }
    return true;
}

fn nk_short_event_name(name: const u8[:]) -> const u8[:] {
    let t = nk_trim(name);
    var last_dot: i64 = -1;
    for i in t.len {
        if t[i] == '.' { last_dot = i; }
    }
    return if last_dot >= 0 && last_dot + 1 < t.len { t[last_dot + 1..] } else { t };
}

fn nukkit_event_name_to_kind(name: const u8[:]) -> i32 {
    let s = nk_short_event_name(name);
    if nk_eq_ci(s, "ServerStartEvent") || nk_eq_ci(s, "PluginEnableEvent") { return NUKKIT_EV_SERVER_START; }
    if nk_eq_ci(s, "ServerStopEvent") || nk_eq_ci(s, "PluginDisableEvent") { return NUKKIT_EV_SERVER_STOP; }
    if nk_eq_ci(s, "PlayerJoinEvent") || nk_eq_ci(s, "PlayerLocallyInitializedEvent") { return NUKKIT_EV_PLAYER_JOIN; }
    if nk_eq_ci(s, "PlayerQuitEvent") || nk_eq_ci(s, "PlayerKickEvent") { return NUKKIT_EV_PLAYER_LEAVE; }
    if nk_eq_ci(s, "PlayerChatEvent") { return NUKKIT_EV_CHAT; }
    if nk_eq_ci(s, "PlayerMoveEvent") || nk_eq_ci(s, "PlayerTeleportEvent") { return NUKKIT_EV_PLAYER_MOVE; }
    if nk_eq_ci(s, "PlayerInteractEvent") || nk_eq_ci(s, "PlayerInteractEntityEvent") { return NUKKIT_EV_PLAYER_INTERACT; }
    if nk_eq_ci(s, "BlockBreakEvent") { return NUKKIT_EV_BLOCK_BREAK; }
    if nk_eq_ci(s, "BlockPlaceEvent") { return NUKKIT_EV_BLOCK_PLACE; }
    if nk_eq_ci(s, "EntityDamageByEntityEvent") { return NUKKIT_EV_PLAYER_ATTACK; }
    if nk_eq_ci(s, "EntityDamageEvent") || nk_eq_ci(s, "EntityDamageByBlockEvent") { return NUKKIT_EV_ENTITY_DAMAGE; }
    if nk_eq_ci(s, "EntityDeathEvent") || nk_eq_ci(s, "PlayerDeathEvent") { return NUKKIT_EV_ENTITY_DEATH; }
    if nk_eq_ci(s, "PlayerCommandPreprocessEvent") || nk_eq_ci(s, "ServerCommandEvent") || nk_eq_ci(s, "RemoteServerCommandEvent") { return NUKKIT_EV_PLAYER_COMMAND; }
    if nk_eq_ci(s, "InventoryTransactionEvent") || nk_eq_ci(s, "InventoryClickEvent") { return NUKKIT_EV_CONTAINER_CLICK; }
    if nk_eq_ci(s, "PlayerDropItemEvent") { return NUKKIT_EV_ITEM_DROP; }
    if nk_eq_ci(s, "InventoryPickupItemEvent") || nk_eq_ci(s, "EntityItemPickupEvent") { return NUKKIT_EV_ITEM_PICKUP; }
    if nk_eq_ci(s, "PlayerRespawnEvent") { return NUKKIT_EV_PLAYER_RESPAWN; }
    return -1;
}

fn event_kind_to_nukkit_name(kind: i32) -> const u8[:] {
    if kind == NUKKIT_EV_SERVER_START { return "ServerStartEvent"; }
    if kind == NUKKIT_EV_SERVER_STOP { return "ServerStopEvent"; }
    if kind == NUKKIT_EV_PLAYER_JOIN { return "PlayerJoinEvent"; }
    if kind == NUKKIT_EV_PLAYER_LEAVE { return "PlayerQuitEvent"; }
    if kind == NUKKIT_EV_CHAT { return "PlayerChatEvent"; }
    if kind == NUKKIT_EV_PLAYER_MOVE { return "PlayerMoveEvent"; }
    if kind == NUKKIT_EV_PLAYER_INTERACT { return "PlayerInteractEvent"; }
    if kind == NUKKIT_EV_BLOCK_BREAK { return "BlockBreakEvent"; }
    if kind == NUKKIT_EV_BLOCK_PLACE { return "BlockPlaceEvent"; }
    if kind == NUKKIT_EV_PLAYER_ATTACK { return "EntityDamageByEntityEvent"; }
    if kind == NUKKIT_EV_ENTITY_DAMAGE { return "EntityDamageEvent"; }
    if kind == NUKKIT_EV_ENTITY_DEATH { return "EntityDeathEvent"; }
    if kind == NUKKIT_EV_PLAYER_COMMAND { return "PlayerCommandPreprocessEvent"; }
    if kind == NUKKIT_EV_CONTAINER_CLICK { return "InventoryTransactionEvent"; }
    if kind == NUKKIT_EV_ITEM_DROP { return "PlayerDropItemEvent"; }
    if kind == NUKKIT_EV_ITEM_PICKUP { return "InventoryPickupItemEvent"; }
    if kind == NUKKIT_EV_PLAYER_RESPAWN { return "PlayerRespawnEvent"; }
    return "";
}
