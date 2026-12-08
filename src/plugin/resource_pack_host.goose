// Milestone 7: Unified Cross-Edition Resource Pack Host Catalog.
//
// Public invariants:
// - Hard DAG rule: leaf `plugin` package (`std` only; zero imports from other `src/` packages).
// - Zero heap allocation: 32-slot fixed-capacity inline catalog with bounded pack identifiers/hashes.
// - Enforces Java 26.3 (pack_format 97.1) 40-char hex SHA-1 and Bedrock 26.66 (format_version 2)
//   36-char hyphenated UUID validation plus per-pack size cap (default 100 MB).
namespace plugin;

import std;

const RP_CATALOG_MAX_PACKS:      i64 = 32;
const RP_DEFAULT_MAX_PACK_BYTES: u64 = 104857600; // 100 MiB default cap
const RP_U64_MAX:                u64 = 0xFFFFFFFFFFFFFFFF;
const RP_JAVA_26_3_FORMAT_MAJOR: u16 = 97;
const RP_JAVA_26_3_FORMAT_MINOR: u16 = 1;
const RP_BEDROCK_26_66_FORMAT:   u16 = 2;

const RP_ERR_INVALID_ID:   i32 = -1;
const RP_ERR_INVALID_SHA1: i32 = -2;
const RP_ERR_INVALID_UUID: i32 = -3;
const RP_ERR_TOO_LARGE:    i32 = -4;
const RP_ERR_FULL:         i32 = -5;
const RP_ERR_DUPLICATE:    i32 = -6;

enum PackTargetEdition {
    JAVA_26_3,
    BEDROCK_26_66,
    BOTH,
}

struct HostedResourcePack {
    pack_id:    u8[..48]          = "",
    edition:    PackTargetEdition = PackTargetEdition.BOTH,
    uuid:       u8[..36]          = "",
    sha1_hex:   u8[..40]          = "",
    size_bytes: u64               = 0,
    required:   bool              = false,
    active:     bool              = false,
}

struct ResourcePackCatalog {
    max_pack_bytes:  u64                      = RP_DEFAULT_MAX_PACK_BYTES,
    max_total_bytes: u64                      = 0,
    total_bytes:     u64                      = 0,
    packs:           HostedResourcePack[..32] = [],
}

// ==================== Internal Validation Helpers ====================

fn rp_is_hex_char(c: u8) -> bool {
    if c >= 48 && c <= 57 { return true; }
    if c >= 65 && c <= 70 { return true; }
    if c >= 97 && c <= 102 { return true; }
    return false;
}

fn rp_is_valid_sha1_hex(s: const u8[:]) -> bool {
    if s.len != 40 { return false; }
    for i in s.len {
        if !rp_is_hex_char(s[i]) { return false; }
    }
    return true;
}

fn rp_is_valid_uuid(s: const u8[:]) -> bool {
    if s.len != 36 { return false; }
    for i in s.len {
        if i == 8 || i == 13 || i == 18 || i == 23 {
            if s[i] != 45 { return false; }
        } else {
            if !rp_is_hex_char(s[i]) { return false; }
        }
    }
    return true;
}

fn rp_bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn rp_copy_48(dst: u8[..48]&, src: const u8[:]) {
    dst.clear();
    for i in src.len {
        if i >= 48 { break; }
        dst.push(src[i]);
    }
}

fn rp_copy_36(dst: u8[..36]&, src: const u8[:]) {
    dst.clear();
    for i in src.len {
        if i >= 36 { break; }
        dst.push(src[i]);
    }
}

fn rp_copy_40(dst: u8[..40]&, src: const u8[:]) {
    dst.clear();
    for i in src.len {
        if i >= 40 { break; }
        dst.push(src[i]);
    }
}

// ==================== Edition Metadata & Matching ====================

fn rp_edition_name(edition: PackTargetEdition) -> const u8[:] {
    if edition == PackTargetEdition.JAVA_26_3 { return "java_26_3"; }
    if edition == PackTargetEdition.BEDROCK_26_66 { return "bedrock_26_66"; }
    return "both";
}

fn rp_edition_format_str(edition: PackTargetEdition) -> const u8[:] {
    if edition == PackTargetEdition.JAVA_26_3 { return "97.1"; }
    if edition == PackTargetEdition.BEDROCK_26_66 { return "2"; }
    return "97.1+2";
}

fn rp_edition_matches(pack_ed: PackTargetEdition, target: PackTargetEdition) -> bool {
    if pack_ed == PackTargetEdition.BOTH || target == PackTargetEdition.BOTH {
        return true;
    }
    return pack_ed == target;
}

fn rp_can_add_bytes(total_bytes: u64, max_total_bytes: u64, size_bytes: u64) -> bool {
    if size_bytes > RP_U64_MAX - total_bytes { return false; }
    if max_total_bytes > 0
        && (total_bytes > max_total_bytes || size_bytes > max_total_bytes - total_bytes)
    {
        return false;
    }
    return true;
}

// ==================== Catalog Lifecycle & Queries ====================

fn rp_catalog_init(cat: ResourcePackCatalog&, max_pack_bytes: u64) {
    cat.packs.clear();
    cat.total_bytes = 0;
    cat.max_pack_bytes = if max_pack_bytes > 0 {
        max_pack_bytes
    } else {
        RP_DEFAULT_MAX_PACK_BYTES
    };
    cat.max_total_bytes = 0;
}

fn rp_catalog_set_max_total_bytes(cat: ResourcePackCatalog&, max_total_bytes: u64) {
    cat.max_total_bytes = max_total_bytes;
}

fn rp_catalog_find(cat: ResourcePackCatalog&, pack_id: const u8[:]) -> i32 {
    for i in cat.packs.len {
        if rp_bytes_eq(cat.packs[i].pack_id, pack_id) {
            return i as i32;
        }
    }
    return -1;
}

fn rp_catalog_register(
    cat:        ResourcePackCatalog&,
    pack_id:    const u8[:],
    edition:    PackTargetEdition,
    uuid:       const u8[:],
    sha1_hex:   const u8[:],
    size_bytes: u64,
    required:   bool,
) -> i32 {
    if pack_id.len == 0 || pack_id.len > 48 { return RP_ERR_INVALID_ID; }
    if size_bytes == 0 || size_bytes > cat.max_pack_bytes { return RP_ERR_TOO_LARGE; }

    let needs_java = edition == PackTargetEdition.JAVA_26_3 || edition == PackTargetEdition.BOTH;
    let needs_bedrock = edition == PackTargetEdition.BEDROCK_26_66 || edition == PackTargetEdition.BOTH;
    if (needs_java || sha1_hex.len > 0) && !rp_is_valid_sha1_hex(sha1_hex) { return RP_ERR_INVALID_SHA1; }
    if (needs_bedrock || uuid.len > 0) && !rp_is_valid_uuid(uuid) { return RP_ERR_INVALID_UUID; }

    if rp_catalog_find(cat, pack_id) >= 0 { return RP_ERR_DUPLICATE; }
    if cat.packs.len >= RP_CATALOG_MAX_PACKS { return RP_ERR_FULL; }
    if !rp_can_add_bytes(cat.total_bytes, cat.max_total_bytes, size_bytes) {
        return RP_ERR_TOO_LARGE;
    }

    var entry = HostedResourcePack {
        edition:    edition,
        size_bytes: size_bytes,
        required:   required,
        active:     true,
    };
    rp_copy_48(entry.pack_id, pack_id);
    if uuid.len > 0 { rp_copy_36(entry.uuid, uuid); }
    if sha1_hex.len > 0 { rp_copy_40(entry.sha1_hex, sha1_hex); }

    let slot = cat.packs.len as i32;
    cat.packs.push(entry);
    cat.total_bytes = cat.total_bytes + size_bytes;
    return slot;
}

fn rp_catalog_set_active(cat: ResourcePackCatalog&, pack_id: const u8[:], active: bool) -> bool {
    let idx = rp_catalog_find(cat, pack_id);
    if idx < 0 { return false; }

    let slot = idx as i64;
    let was_active = cat.packs[slot].active;
    if was_active == active { return true; }

    let pack_size = cat.packs[slot].size_bytes;
    if active {
        if !rp_can_add_bytes(cat.total_bytes, cat.max_total_bytes, pack_size) {
            return false;
        }
        cat.total_bytes = cat.total_bytes + pack_size;
    } else {
        if pack_size >= cat.total_bytes {
            cat.total_bytes = 0;
        } else {
            cat.total_bytes = cat.total_bytes - pack_size;
        }
    }

    cat.packs[slot].active = active;
    return true;
}

fn rp_catalog_count_for_edition(cat: ResourcePackCatalog&, edition: PackTargetEdition) -> i32 {
    var count: i32 = 0;
    for i in cat.packs.len {
        if !cat.packs[i].active { continue; }
        if rp_edition_matches(cat.packs[i].edition, edition) {
            count = count + 1;
        }
    }
    return count;
}

fn rp_catalog_requires_prompt(cat: ResourcePackCatalog&, edition: PackTargetEdition) -> bool {
    for i in cat.packs.len {
        if !cat.packs[i].active || !cat.packs[i].required { continue; }
        if rp_edition_matches(cat.packs[i].edition, edition) {
            return true;
        }
    }
    return false;
}
