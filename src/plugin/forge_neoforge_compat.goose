// Milestone 6: Forge (`mods.toml`) and NeoForge (`neoforge.mods.toml`)
// metadata parser, compatibility tier classifier, and ExtensionManifest mapper.
// Zero-heap, fixed-capacity, panic-free; hard DAG (imports only `std` and `plugin.types`).

namespace plugin;

import std;
import plugin.types;

const FORGE_SIDE_BOTH:   u8 = 0;
const FORGE_SIDE_SERVER: u8 = 1;
const FORGE_SIDE_CLIENT: u8 = 2;

const FORGE_TIER_UNSUPPORTED: u8 = 0;
const FORGE_TIER_SUPPORTED:   u8 = 1;

const MAX_FORGE_DEPS: i64 = 8;

struct ForgeModMeta {
    mod_loader:   u8[..32]      = "",
    mod_id:       u8[..64]      = "",
    version:      u8[..32]      = "",
    display_name: u8[..64]      = "",
    is_neoforge:  bool          = false,
    side:         u8            = FORGE_SIDE_BOTH,
    dep_count:    u8            = 0,
    depends:      u8[..64][..8] = [],
}

fn fg_ascii_lower(b: u8) -> u8 {
    if b >= 65 && b <= 90 { return b + 32; }
    return b;
}

fn fg_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn fg_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if fg_ascii_lower(a[i]) != fg_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn fg_starts_with(s: const u8[:], prefix: const u8[:]) -> bool {
    return s.len >= prefix.len && fg_eq(s[0..prefix.len], prefix);
}

fn fg_is_ws(b: u8) -> bool {
    return b == 32 || b == 9 || b == 13;
}

fn fg_trim(s: const u8[:]) -> const u8[:] {
    var a: i64 = 0;
    var b: i64 = s.len;
    while a < b && fg_is_ws(s[a]) { a += 1; }
    while b > a && fg_is_ws(s[b - 1]) { b -= 1; }
    return s[a..b];
}

fn fg_strip_comment(line: const u8[:]) -> const u8[:] {
    var in_dq: bool = false;
    var in_sq: bool = false;
    var i:     i64  = 0;
    let n: i64 = line.len;
    while i < n {
        let c: u8 = line[i];
        if in_dq {
            if c == 92 && i + 1 < n { i += 2; continue; }
            if c == 34 { in_dq = false; }
        } else if in_sq {
            if c == 39 { in_sq = false; }
        } else if c == 34 {
            in_dq = true;
        } else if c == 39 {
            in_sq = true;
        } else if c == 35 {
            return line[0..i];
        }
        i += 1;
    }
    return line;
}

fn fg_unquote(s: const u8[:]) -> const u8[:] {
    let t: const u8[:] = fg_trim(s);
    if t.len >= 6 && fg_starts_with(t, "\"\"\"") && fg_eq(t[t.len - 3..t.len], "\"\"\"") {
        return t[3..t.len - 3];
    }
    if t.len >= 2 && ((t[0] == 34 && t[t.len - 1] == 34) || (t[0] == 39 && t[t.len - 1] == 39)) {
        return t[1..t.len - 1];
    }
    return t;
}

fn fg_parse_side(val: const u8[:]) -> u8 {
    if fg_eq_ci(val, "SERVER") { return FORGE_SIDE_SERVER; }
    if fg_eq_ci(val, "CLIENT") { return FORGE_SIDE_CLIENT; }
    return FORGE_SIDE_BOTH;
}

fn fg_has_dep(meta: ForgeModMeta&, dep_id: const u8[:]) -> bool {
    for i in meta.depends.len {
        if fg_eq(meta.depends[i], dep_id) { return true; }
    }
    return false;
}

fn fg_add_dep(meta: ForgeModMeta&, dep_id: const u8[:]) {
    if dep_id.len == 0 || meta.depends.len >= MAX_FORGE_DEPS { return; }
    if fg_has_dep(meta, dep_id) { return; }
    var buf: u8[..64] = "";
    copy_ext_64(buf, dep_id);
    meta.depends.push(buf);
    meta.dep_count = meta.depends.len as u8;
}

fn parse_mods_toml(toml_text: const u8[:], is_neoforge: bool, out: ForgeModMeta&) -> bool {
    out.mod_loader.clear();
    out.mod_id.clear();
    out.version.clear();
    out.display_name.clear();
    out.is_neoforge = is_neoforge;
    out.side = FORGE_SIDE_BOTH;
    out.dep_count = 0;
    out.depends.clear();

    // Section state: 0=root, 1=[[mods]] (primary), 2=[[dependencies.*]], 3=other
    var sec:       u8 = 0;
    var mods_seen: u8 = 0;
    let n: i64 = toml_text.len;
    var pos: i64 = 0;

    while pos < n {
        var end: i64 = pos;
        while end < n && toml_text[end] != 10 { end += 1; }
        let clean: const u8[:] = fg_trim(fg_strip_comment(toml_text[pos..end]));
        pos = end + 1;
        if clean.len == 0 { continue; }

        if clean[0] == 91 {
            if fg_eq(clean, "[[mods]]") {
                mods_seen += 1;
                if mods_seen == 1 { sec = 1; } else { sec = 3; }
            } else if fg_starts_with(clean, "[[dependencies") {
                sec = 2;
            } else {
                sec = 3;
            }
            continue;
        }

        var eq_pos: i64 = -1;
        for i in clean.len {
            if clean[i] == 61 { eq_pos = i; break; }
        }
        if eq_pos <= 0 || eq_pos + 1 >= clean.len { continue; }

        let key: const u8[:] = fg_trim(clean[0..eq_pos]);
        let val: const u8[:] = fg_unquote(clean[eq_pos + 1..clean.len]);

        if sec == 0 {
            if fg_eq(key, "modLoader") {
                copy_ext_32(out.mod_loader, val);
            } else if fg_eq(key, "side") {
                out.side = fg_parse_side(val);
            } else if fg_eq(key, "clientSideOnly") && fg_eq_ci(val, "true") {
                out.side = FORGE_SIDE_CLIENT;
            }
        } else if sec == 1 {
            if fg_eq(key, "modId") {
                copy_ext_64(out.mod_id, val);
            } else if fg_eq(key, "version") {
                copy_ext_32(out.version, val);
            } else if fg_eq(key, "displayName") {
                copy_ext_64(out.display_name, val);
            } else if fg_eq(key, "modLoader") {
                copy_ext_32(out.mod_loader, val);
            } else if fg_eq(key, "side") {
                out.side = fg_parse_side(val);
            } else if fg_eq(key, "clientSideOnly") && fg_eq_ci(val, "true") {
                out.side = FORGE_SIDE_CLIENT;
            }
        } else if sec == 2 {
            if fg_eq(key, "modId") {
                fg_add_dep(out, val);
            }
        }
    }

    return out.mod_id.len > 0;
}

fn forge_classify_compat_tier(meta: ForgeModMeta&) -> u8 {
    if meta.mod_id.len == 0 || meta.side == FORGE_SIDE_CLIENT {
        return FORGE_TIER_UNSUPPORTED;
    }
    if meta.side == FORGE_SIDE_BOTH || meta.side == FORGE_SIDE_SERVER {
        return FORGE_TIER_SUPPORTED;
    }
    return FORGE_TIER_UNSUPPORTED;
}

fn forge_meta_to_manifest(meta: ForgeModMeta&, out: ExtensionManifest&) -> bool {
    if meta.mod_id.len == 0 || forge_classify_compat_tier(meta) == FORGE_TIER_UNSUPPORTED {
        return false;
    }

    copy_ext_64(out.id, meta.mod_id);
    if meta.display_name.len > 0 {
        copy_ext_64(out.name, meta.display_name);
    } else {
        copy_ext_64(out.name, meta.mod_id);
    }
    if meta.version.len > 0 {
        copy_ext_32(out.version, meta.version);
    } else {
        copy_ext_32(out.version, "0.0.0");
    }
    if meta.is_neoforge {
        copy_ext_32(out.api_version, "neoforge-26.3");
    } else {
        copy_ext_32(out.api_version, "forge-26.3");
    }

    out.provider = PROVIDER_FORGE;
    out.capabilities = CAP_COMMANDS
        | CAP_EVENTS
        | CAP_WORLD_READ
        | CAP_WORLD_WRITE
        | CAP_ENTITIES
        | CAP_INVENTORY
        | CAP_CUSTOM_CONTENT;

    out.deps.clear();
    for i in meta.depends.len {
        if out.deps.len >= MAX_EXT_DEPS { break; }
        var spec: DependencySpec = DependencySpec {};
        copy_ext_64(spec.id, meta.depends[i]);
        spec.optional = false;
        out.deps.push(spec);
    }
    out.dep_count = out.deps.len as u8;
    out.conflicts.clear();
    out.conflict_count = 0;
    return true;
}
