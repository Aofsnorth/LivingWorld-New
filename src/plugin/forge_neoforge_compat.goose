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

const MAX_FORGE_DEPS: i64 = MAX_EXT_DEPS;

struct ForgeModMeta {
    mod_loader:   u8[..32]       = "",
    mod_id:       u8[..64]       = "",
    version:      u8[..32]       = "",
    display_name: u8[..64]       = "",
    is_neoforge:  bool           = false,
    side:         u8             = FORGE_SIDE_BOTH,
    dep_count:    u8             = 0,
    depends:      u8[..64][..16] = [],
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
    if t.len >= 6
        && ((fg_starts_with(t, "\"\"\"") && fg_eq(t[t.len - 3..t.len], "\"\"\""))
            || (fg_starts_with(t, "'''") && fg_eq(t[t.len - 3..t.len], "'''")))
    {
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

fn fg_extract_deps_target(clean: const u8[:], out_target: u8[..64]&) -> bool {
    out_target.clear();
    // Must be `[[dependencies.<modid>]]` with non-empty valid target segment.
    if clean.len < 18 || !fg_starts_with(clean, "[[dependencies.") { return false; }
    if !fg_eq(clean[clean.len - 2..clean.len], "]]") { return false; }
    let raw_target: const u8[:] = fg_trim(clean[15..clean.len - 2]);
    if raw_target.len == 0 { return false; }
    if (raw_target[0] == 34 && raw_target[raw_target.len - 1] == 34)
        || (raw_target[0] == 39 && raw_target[raw_target.len - 1] == 39)
    {
        if raw_target.len < 3 { return false; }
        let q: u8 = raw_target[0];
        var i: i64 = 1;
        while i < raw_target.len - 1 {
            if raw_target[i] == q { return false; }
            i += 1;
        }
        let inner: const u8[:] = raw_target[1..raw_target.len - 1];
        if inner.len == 0 || inner.len > MAX_EXT_ID_LEN { return false; }
        copy_ext_64(out_target, inner);
        return out_target.len > 0;
    }
    if raw_target.len > MAX_EXT_ID_LEN { return false; }
    for i in raw_target.len {
        let c:  u8   = raw_target[i];
        let ok: bool = (c >= 97 && c <= 122) || (c >= 65 && c <= 90)
            || (c >= 48 && c <= 57) || c == 95 || c == 45;
        if !ok { return false; }
    }
    copy_ext_64(out_target, raw_target);
    return out_target.len > 0;
}

fn fg_is_valid_deps_header(clean: const u8[:]) -> bool {
    var tmp: u8[..64] = "";
    return fg_extract_deps_target(clean, tmp);
}

fn fg_add_dep(meta: ForgeModMeta&, dep_id: const u8[:]) {
    if dep_id.len == 0 || dep_id.len > MAX_EXT_ID_LEN || meta.depends.len >= MAX_FORGE_DEPS { return; }
    var buf: u8[..64] = "";
    copy_ext_64(buf, dep_id);
    if fg_has_dep(meta, buf) { return; }
    meta.depends.push(buf);
    meta.dep_count = meta.depends.len as u8;
}

fn fg_flush_dep(
    out:          ForgeModMeta&,
    active:       bool,
    invalid_id:   bool,
    mod_id:       const u8[:],
    mandatory:    bool,
    optional:     bool,
    incompatible: bool,
    side:         u8,
) {
    if !active || invalid_id || mod_id.len == 0 { return; }
    if !mandatory || optional || incompatible || side == FORGE_SIDE_CLIENT { return; }
    fg_add_dep(out, mod_id);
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
    var sec:           u8       = 0;
    var mods_seen:     i64      = 0;
    var dep_active:    bool     = false;
    var dep_invalid:   bool     = false;
    var dep_mod_id:    u8[..64] = "";
    var dep_mandatory: bool     = true;
    var dep_optional:  bool     = false;
    var dep_incompat:  bool     = false;
    var dep_side:      u8       = FORGE_SIDE_BOTH;
    let n: i64 = toml_text.len;
    var pos: i64 = 0;

    while pos < n {
        var end: i64 = pos;
        while end < n && toml_text[end] != 10 { end += 1; }
        let clean: const u8[:] = fg_trim(fg_strip_comment(toml_text[pos..end]));
        pos = end + 1;
        if clean.len == 0 { continue; }

        if clean[0] == 91 {
            fg_flush_dep(out, dep_active, dep_invalid, dep_mod_id, dep_mandatory, dep_optional, dep_incompat, dep_side);
            dep_active = false;
            dep_invalid = false;
            dep_mod_id.clear();
            dep_mandatory = true;
            dep_optional = false;
            dep_incompat = false;
            dep_side = FORGE_SIDE_BOTH;

            if fg_starts_with(clean, "[[") {
                if clean.len < 5 || !fg_eq(clean[clean.len - 2..clean.len], "]]") {
                    return false;
                }
            } else if clean.len < 3 || clean[clean.len - 1] != 93 {
                return false;
            }

            if fg_eq(clean, "[[mods]]") {
                if mods_seen < 2 { mods_seen += 1; }
                if mods_seen == 1 { sec = 1; } else { sec = 3; }
            } else if fg_starts_with(clean, "[[dependencies") {
                // Distinguish malformed `[[dependencies...]]` from unrelated `[[dependencies_foo]]`.
                if clean.len == 16 && fg_eq(clean, "[[dependencies]]") {
                    return false;
                }
                if clean.len > 14 && (clean[14] == 46 || clean[14] == 93 || fg_is_ws(clean[14])) {
                    var dep_target: u8[..64] = "";
                    if !fg_extract_deps_target(clean, dep_target) { return false; }
                    if out.mod_id.len == 0 || fg_eq(dep_target, out.mod_id) {
                        sec = 2;
                        dep_active = true;
                    } else {
                        sec = 3;
                    }
                } else {
                    sec = 3;
                }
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
                if val.len > MAX_EXT_ID_LEN {
                    out.mod_id.clear();
                    return false;
                }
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
                if val.len > MAX_EXT_ID_LEN {
                    dep_invalid = true;
                    dep_mod_id.clear();
                } else {
                    dep_invalid = false;
                    copy_ext_64(dep_mod_id, val);
                }
            } else if fg_eq(key, "mandatory") {
                if fg_eq_ci(val, "false") { dep_mandatory = false; }
                else if fg_eq_ci(val, "true") { dep_mandatory = true; }
            } else if fg_eq(key, "type") {
                if fg_eq_ci(val, "optional") || fg_eq_ci(val, "discouraged") {
                    dep_optional = true;
                    dep_incompat = false;
                } else if fg_eq_ci(val, "incompatible") {
                    dep_incompat = true;
                } else if fg_eq_ci(val, "required") {
                    dep_optional = false;
                    dep_incompat = false;
                }
            } else if fg_eq(key, "side") {
                dep_side = fg_parse_side(val);
            }
        }
    }

    fg_flush_dep(out, dep_active, dep_invalid, dep_mod_id, dep_mandatory, dep_optional, dep_incompat, dep_side);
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
    if meta.mod_id.len == 0 || meta.mod_id.len > MAX_EXT_ID_LEN
        || forge_classify_compat_tier(meta) == FORGE_TIER_UNSUPPORTED
    {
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
        if meta.depends[i].len == 0 || meta.depends[i].len > MAX_EXT_ID_LEN { continue; }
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
