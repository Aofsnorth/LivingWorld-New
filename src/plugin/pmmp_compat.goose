// Milestone 5 PocketMine-MP (API 5.x) compatibility metadata parser, Phar stub
// validator, Universal Extension Manifest translator, and event name <-> EventKind mapper.
// Hard DAG rule: imports ONLY `std` and intra-package `plugin.types` (zero external `src/` deps).
namespace plugin;

import std;
import plugin.types;

const MAX_PMMP_DEPENDS:  i64 = MAX_EXT_DEPS;
const PMMP_DEFAULT_CAPS: u32 = CAP_COMMANDS | CAP_EVENTS | CAP_WORLD_READ | CAP_WORLD_WRITE | CAP_ENTITIES | CAP_INVENTORY | CAP_SCHEDULER;

// Canonical EventKind ordinals matching `src/plugin/plugin.goose`.
const PMMP_EV_SERVER_START:    i32 = 0;
const PMMP_EV_SERVER_STOP:     i32 = 1;
const PMMP_EV_PLAYER_JOIN:     i32 = 2;
const PMMP_EV_PLAYER_LEAVE:    i32 = 3;
const PMMP_EV_CHAT:            i32 = 4;
const PMMP_EV_PLAYER_MOVE:     i32 = 5;
const PMMP_EV_PLAYER_INTERACT: i32 = 6;
const PMMP_EV_BLOCK_BREAK:     i32 = 7;
const PMMP_EV_BLOCK_PLACE:     i32 = 8;
const PMMP_EV_PLAYER_ATTACK:   i32 = 9;
const PMMP_EV_ENTITY_DAMAGE:   i32 = 10;
const PMMP_EV_ENTITY_DEATH:    i32 = 11;
const PMMP_EV_PLAYER_COMMAND:  i32 = 12;
const PMMP_EV_CONTAINER_CLICK: i32 = 13;
const PMMP_EV_ITEM_DROP:       i32 = 14;
const PMMP_EV_ITEM_PICKUP:     i32 = 15;
const PMMP_EV_PLAYER_RESPAWN:  i32 = 16;

struct PmmpPluginMeta {
    name:          u8[..64]       = "",
    version:       u8[..32]       = "",
    main_class:    u8[..128]      = "",
    api_version:   u8[..16]       = "",
    mcpe_protocol: i32            = 0,
    depend_count:  u8             = 0,
    depends:       u8[..64][..16] = [],
}

fn pm_lower(c: u8) -> u8 { return if c >= 'A' && c <= 'Z' { c + 32 } else { c }; }

fn pm_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len { if pm_lower(a[i]) != pm_lower(b[i]) { return false; } }
    return true;
}

fn pm_trim(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n') { a++; }
    while b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n') { b--; }
    return s[a..b];
}

fn pm_strip_comment(line: const u8[:]) -> const u8[:] {
    var sq = false;
    var dq = false;
    var i: i64 = 0;
    while i < line.len {
        let c = line[i];
        if dq {
            if c == '\\' && i + 1 < line.len { i += 2; continue; }
            if c == '"' { dq = false; }
        } else if sq {
            if c == '\'' && i + 1 < line.len && line[i + 1] == '\'' { i += 2; continue; }
            if c == '\'' { sq = false; }
        } else if c == '\'' {
            sq = true;
        } else if c == '"' {
            dq = true;
        } else if c == '#' && (i == 0 || line[i - 1] == ' ' || line[i - 1] == '\t') {
            return line[0..i];
        }
        i++;
    }
    return line;
}

fn pm_is_doc_marker(t: const u8[:]) -> bool {
    return t.len == 3 && (
        (t[0] == '-' && t[1] == '-' && t[2] == '-')
        || (t[0] == '.' && t[1] == '.' && t[2] == '.')
    );
}

fn pm_unquote(raw: const u8[:]) -> const u8[:] {
    let s = pm_trim(raw);
    if s.len >= 2 && ((s[0] == '"' && s[s.len - 1] == '"') || (s[0] == '\'' && s[s.len - 1] == '\'')) {
        return s[1..s.len - 1];
    }
    return s;
}

fn pm_copy_16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 16 { src.len } else { 16 };
    for i in n { dst.push(src[i]); }
}

fn pm_normalize_id(dst: u8[..64]&, src: const u8[:]) -> bool {
    dst.clear();
    let trimmed = pm_trim(src);
    if trimmed.len == 0 { return false; }
    // Reject explicit path traversal segments (`..`, `.`) and path separators.
    if (trimmed.len == 1 && trimmed[0] == '.')
        || (trimmed.len == 2 && trimmed[0] == '.' && trimmed[1] == '.')
    {
        return false;
    }
    for i in trimmed.len {
        let raw_c = trimmed[i];
        if raw_c == '/' || raw_c == '\\' || raw_c == 0 { return false; }
        if raw_c == '.' && i + 1 < trimmed.len && trimmed[i + 1] == '.' { return false; }
    }
    let lim = if trimmed.len < MAX_EXT_ID_LEN { trimmed.len } else { MAX_EXT_ID_LEN };
    var has_alnum = false;
    for i in lim {
        let c = pm_lower(trimmed[i]);
        let is_alnum = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9');
        if is_alnum { has_alnum = true; }
        let ok = is_alnum || c == '_' || c == '-' || c == '.';
        dst.push(if ok { c } else { '_' });
    }
    if !has_alnum || dst.len == 0 || dst[0] == '.' || dst[dst.len - 1] == '.' {
        dst.clear();
        return false;
    }
    return true;
}

fn pm_parse_i32(raw: const u8[:]) -> i32 {
    let s = pm_unquote(raw);
    if s.len == 0 { return 0; }
    var idx: i64 = 0;
    var neg = false;
    if s[0] == '-' { neg = true; idx = 1; } else if s[0] == '+' { idx = 1; }
    if idx >= s.len { return 0; }
    let max_mag: i64 = if neg { 2147483648 } else { 2147483647 };
    var acc: i64 = 0;
    while idx < s.len {
        let c = s[idx];
        if c < '0' || c > '9' { return 0; }
        let digit: i64 = c - '0';
        if acc > (max_mag - digit) / 10 { return 0; }
        acc = acc * 10 + digit;
        idx++;
    }
    return (if neg { -acc } else { acc }) as i32;
}

fn pm_first_inline(raw: const u8[:]) -> const u8[:] {
    let s = pm_trim(raw);
    if s.len == 0 { return ""; }
    if s[0] == '[' {
        if s.len < 2 || s[s.len - 1] != ']' { return ""; }
        let inner = s[1..s.len - 1];
        var comma: i64 = inner.len;
        for i in inner.len { if inner[i] == ',' { comma = i; break; } }
        return pm_unquote(inner[0..comma]);
    }
    return pm_unquote(s);
}

fn pm_push_depend(out: PmmpPluginMeta&, raw: const u8[:]) {
    let dep = pm_unquote(raw);
    if dep.len == 0 || out.depends.len >= MAX_PMMP_DEPENDS { return; }
    var item: u8[..64] = "";
    copy_ext_64(item, dep);
    out.depends.push(item);
    out.depend_count = out.depends.len as u8;
}

fn pm_parse_inline_depends(out: PmmpPluginMeta&, raw: const u8[:]) {
    let s = pm_trim(raw);
    if s.len == 0 { return; }
    if s[0] == '[' {
        if s.len < 2 || s[s.len - 1] != ']' { return; }
        let inner = s[1..s.len - 1];
        var start: i64 = 0;
        var pos:   i64 = 0;
        var sq = false;
        var dq = false;
        while pos <= inner.len {
            if pos == inner.len || (inner[pos] == ',' && !sq && !dq) {
                pm_push_depend(out, inner[start..pos]);
                start = pos + 1;
            } else {
                let c = inner[pos];
                if dq {
                    if c == '\\' && pos + 1 < inner.len { pos++; }
                    else if c == '"' { dq = false; }
                } else if sq {
                    if c == '\'' && pos + 1 < inner.len && inner[pos + 1] == '\'' { pos++; }
                    else if c == '\'' { sq = false; }
                } else if c == '"' { dq = true; }
                else if c == '\'' { sq = true; }
            }
            pos++;
        }
    } else {
        pm_push_depend(out, s);
    }
}

fn parse_pmmp_plugin_yml(text: const u8[:], out: PmmpPluginMeta&) -> bool {
    out.name.clear();
    out.version.clear();
    out.main_class.clear();
    out.api_version.clear();
    out.mcpe_protocol = 0;
    out.depend_count = 0;
    out.depends.clear();

    var list_mode: u8  = 0; // 0=none, 1=depend, 2=api, 3=mcpe-protocol
    var pos:       i64 = 0;
    while pos < text.len {
        var eol = pos;
        while eol < text.len && text[eol] != '\n' { eol++; }
        let raw_line = pm_strip_comment(text[pos..eol]);
        pos = if eol < text.len { eol + 1 } else { text.len };

        var indent: i64 = 0;
        while indent < raw_line.len && (raw_line[indent] == ' ' || raw_line[indent] == '\t') { indent++; }
        let trimmed = pm_trim(raw_line);
        if trimmed.len == 0 { continue; }

        if pm_is_doc_marker(trimmed) {
            list_mode = 0;
            continue;
        }

        if list_mode != 0 && trimmed.len >= 2 && trimmed[0] == '-' && (trimmed[1] == ' ' || trimmed[1] == '\t') {
            let item = pm_unquote(trimmed[2..]);
            if list_mode == 1 { pm_push_depend(out, item); }
            else if list_mode == 2 && out.api_version.len == 0 && item.len > 0 { pm_copy_16(out.api_version, item); }
            else if list_mode == 3 && out.mcpe_protocol == 0 { out.mcpe_protocol = pm_parse_i32(item); }
            continue;
        }
        if indent > 0 { continue; }
        list_mode = 0;

        var colon: i64 = -1;
        for i in trimmed.len { if trimmed[i] == ':' { colon = i; break; } }
        if colon <= 0 { continue; }

        let key = pm_trim(trimmed[0..colon]);
        let val = pm_trim(trimmed[colon + 1..]);
        if pm_eq_ci(key, "name") { copy_ext_64(out.name, pm_unquote(val)); }
        else if pm_eq_ci(key, "version") { copy_ext_32(out.version, pm_unquote(val)); }
        else if pm_eq_ci(key, "main") { copy_ext_128(out.main_class, pm_unquote(val)); }
        else if pm_eq_ci(key, "api") {
            if val.len == 0 { list_mode = 2; } else { pm_copy_16(out.api_version, pm_first_inline(val)); }
        } else if pm_eq_ci(key, "mcpe-protocol") {
            if val.len == 0 { list_mode = 3; } else { out.mcpe_protocol = pm_parse_i32(pm_first_inline(val)); }
        } else if pm_eq_ci(key, "depend") {
            if val.len == 0 { list_mode = 1; } else { pm_parse_inline_depends(out, val); }
        }
    }
    return out.name.len > 0 && out.main_class.len > 0 && out.api_version.len > 0;
}

fn pmmp_meta_to_manifest(meta: PmmpPluginMeta&, out: ExtensionManifest&) -> bool {
    if meta.name.len == 0 || meta.main_class.len == 0 || meta.api_version.len == 0 { return false; }
    if !pm_normalize_id(out.id, meta.name) { return false; }
    copy_ext_64(out.name, meta.name);
    copy_ext_32(out.version, if meta.version.len > 0 { meta.version } else { "0.0.0" });
    copy_ext_32(out.api_version, meta.api_version);
    out.provider = PROVIDER_POCKETMINE;
    out.capabilities = PMMP_DEFAULT_CAPS;
    out.deps.clear();
    let dlim: i64 = if meta.depend_count < meta.depends.len { meta.depend_count } else { meta.depends.len };
    for i in dlim {
        if out.deps.len >= MAX_EXT_DEPS { break; }
        var spec = DependencySpec {};
        spec.optional = false;
        if pm_normalize_id(spec.id, meta.depends[i]) { out.deps.push(spec); }
    }
    out.dep_count = out.deps.len as u8;
    out.conflicts.clear();
    out.conflict_count = 0;
    return true;
}

fn pm_is_ident_char(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
}

fn is_valid_phar_stub(bytes: const u8[:]) -> bool {
    let marker = "__HALT_COMPILER();";
    let scan_len: i64 = if bytes.len < 65536 { bytes.len } else { 65536 };
    var start: i64 = 0;
    // Allow optional UTF-8 BOM before opening `<?php` tag.
    if scan_len >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
        start = 3;
    }
    if scan_len - start < 6 + marker.len + 2 { return false; }
    if !pm_eq_ci(bytes[start..start + 5], "<?php") { return false; }
    let after_tag = bytes[start + 5];
    if after_tag != ' ' && after_tag != '\t' && after_tag != '\r' && after_tag != '\n' {
        return false;
    }
    var i: i64 = start + 6;
    var in_sq = false;
    var in_dq = false;
    var in_line_cmt = false;
    var in_blk_cmt = false;
    while i < scan_len {
        let c = bytes[i];
        if c == 0 { return false; }
        if in_line_cmt {
            if c == '\n' { in_line_cmt = false; }
            i++;
            continue;
        }
        if in_blk_cmt {
            if c == '*' && i + 1 < scan_len && bytes[i + 1] == '/' {
                in_blk_cmt = false;
                i += 2;
                continue;
            }
            i++;
            continue;
        }
        if in_sq {
            if c == '\\' && i + 1 < scan_len { i += 2; continue; }
            if c == '\'' { in_sq = false; }
            i++;
            continue;
        }
        if in_dq {
            if c == '\\' && i + 1 < scan_len { i += 2; continue; }
            if c == '"' { in_dq = false; }
            i++;
            continue;
        }
        if c == '\'' { in_sq = true; i++; continue; }
        if c == '"' { in_dq = true; i++; continue; }
        if c == '/' && i + 1 < scan_len && bytes[i + 1] == '/' { in_line_cmt = true; i += 2; continue; }
        if c == '#' { in_line_cmt = true; i++; continue; }
        if c == '/' && i + 1 < scan_len && bytes[i + 1] == '*' { in_blk_cmt = true; i += 2; continue; }

        if i + marker.len <= scan_len
            && !pm_is_ident_char(bytes[i - 1])
            && pm_eq_ci(bytes[i..i + marker.len], marker)
        {
            var k: i64 = i + marker.len;
            while k < scan_len && (bytes[k] == ' ' || bytes[k] == '\t') { k++; }
            if k + 2 <= scan_len && bytes[k] == '?' && bytes[k + 1] == '>' {
                return true;
            }
            return false;
        }
        i++;
    }
    return false;
}

fn pm_short_event_name(name: const u8[:]) -> const u8[:] {
    let s = pm_trim(name);
    var start: i64 = 0;
    for i in s.len { if s[i] == '\\' || s[i] == '.' { start = i + 1; } }
    return s[start..];
}

fn pmmp_event_name_to_kind(name: const u8[:]) -> i32 {
    let s = pm_short_event_name(name);
    if pm_eq_ci(s, "ServerStartEvent") || pm_eq_ci(s, "PluginEnableEvent") { return PMMP_EV_SERVER_START; }
    if pm_eq_ci(s, "ServerStopEvent") || pm_eq_ci(s, "PluginDisableEvent") { return PMMP_EV_SERVER_STOP; }
    if pm_eq_ci(s, "PlayerJoinEvent") { return PMMP_EV_PLAYER_JOIN; }
    if pm_eq_ci(s, "PlayerQuitEvent") { return PMMP_EV_PLAYER_LEAVE; }
    if pm_eq_ci(s, "PlayerChatEvent") { return PMMP_EV_CHAT; }
    if pm_eq_ci(s, "PlayerMoveEvent") { return PMMP_EV_PLAYER_MOVE; }
    if pm_eq_ci(s, "PlayerInteractEvent") { return PMMP_EV_PLAYER_INTERACT; }
    if pm_eq_ci(s, "BlockBreakEvent") { return PMMP_EV_BLOCK_BREAK; }
    if pm_eq_ci(s, "BlockPlaceEvent") { return PMMP_EV_BLOCK_PLACE; }
    if pm_eq_ci(s, "EntityDamageByEntityEvent") { return PMMP_EV_PLAYER_ATTACK; }
    if pm_eq_ci(s, "EntityDamageEvent") { return PMMP_EV_ENTITY_DAMAGE; }
    if pm_eq_ci(s, "EntityDeathEvent") || pm_eq_ci(s, "PlayerDeathEvent") { return PMMP_EV_ENTITY_DEATH; }
    if pm_eq_ci(s, "CommandEvent") || pm_eq_ci(s, "PlayerCommandPreprocessEvent") { return PMMP_EV_PLAYER_COMMAND; }
    if pm_eq_ci(s, "InventoryTransactionEvent") { return PMMP_EV_CONTAINER_CLICK; }
    if pm_eq_ci(s, "PlayerDropItemEvent") { return PMMP_EV_ITEM_DROP; }
    if pm_eq_ci(s, "EntityItemPickupEvent") { return PMMP_EV_ITEM_PICKUP; }
    if pm_eq_ci(s, "PlayerRespawnEvent") { return PMMP_EV_PLAYER_RESPAWN; }
    return -1;
}

fn event_kind_to_pmmp_name(kind: i32) -> const u8[:] {
    if kind == PMMP_EV_SERVER_START { return "PluginEnableEvent"; }
    if kind == PMMP_EV_SERVER_STOP { return "PluginDisableEvent"; }
    if kind == PMMP_EV_PLAYER_JOIN { return "PlayerJoinEvent"; }
    if kind == PMMP_EV_PLAYER_LEAVE { return "PlayerQuitEvent"; }
    if kind == PMMP_EV_CHAT { return "PlayerChatEvent"; }
    if kind == PMMP_EV_PLAYER_MOVE { return "PlayerMoveEvent"; }
    if kind == PMMP_EV_PLAYER_INTERACT { return "PlayerInteractEvent"; }
    if kind == PMMP_EV_BLOCK_BREAK { return "BlockBreakEvent"; }
    if kind == PMMP_EV_BLOCK_PLACE { return "BlockPlaceEvent"; }
    if kind == PMMP_EV_PLAYER_ATTACK { return "EntityDamageByEntityEvent"; }
    if kind == PMMP_EV_ENTITY_DAMAGE { return "EntityDamageEvent"; }
    if kind == PMMP_EV_ENTITY_DEATH { return "EntityDeathEvent"; }
    if kind == PMMP_EV_PLAYER_COMMAND { return "CommandEvent"; }
    if kind == PMMP_EV_CONTAINER_CLICK { return "InventoryTransactionEvent"; }
    if kind == PMMP_EV_ITEM_DROP { return "PlayerDropItemEvent"; }
    if kind == PMMP_EV_ITEM_PICKUP { return "EntityItemPickupEvent"; }
    if kind == PMMP_EV_PLAYER_RESPAWN { return "PlayerRespawnEvent"; }
    return "";
}
