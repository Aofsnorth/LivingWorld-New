// One-way DataVersion 5023 (Java 26.3) persistence upgrade policy, fail-closed version refusal,
// and canonical Entity / BlockEntity persistence schema validation & UUID/metadata normalization.
// Edition-agnostic world layer: zero imports from src/protocol/*.
//
// Public invariants:
// - Fail-closed version gate: accepts `5023` (`Current`), upgrades `[1451..5022]` one-way (`UpgradeOneWay`),
//   and refuses `< 1451` or `> 5023` without mutating world data.
// - Persistence records use fixed inline string buffers (`64`/`512` B) and big-endian 16-byte -> `i32[4]` UUIDs.
namespace persistence_upgrade;

import std;
import math;
import binary;

const DATA_VERSION_26_3:            i32         = 5023;
const DATA_VERSION_MIN_UPGRADEABLE: i32         = 1451; // Java 1.13 "The Flattening"
const MC_VERSION_26_3:              const u8[:] = "26.3";

enum UpgradeDecision {
    Current,
    UpgradeOneWay,
    RefuseTooOld,
    RefuseFuture,
}

struct UpgradeResult {
    decision:       UpgradeDecision = UpgradeDecision.Current,
    source_version: i32             = 5023,
    target_version: i32             = 5023,
    upgraded:       bool            = false,
    ok:             bool            = false,
}

// Canonical Java 26.3 (DataVersion 5023) Entity persistence record.
struct EntityPersistData {
    id:                        u8[..64] = "",
    uuid:                      i32[4]   = [0, 0, 0, 0],
    pos:                       f64[3]   = [0.0, 0.0, 0.0],
    motion:                    f64[3]   = [0.0, 0.0, 0.0],
    rotation:                  f32[2]   = [0.0, 0.0],
    health:                    f32      = 20.0,
    air:                       i16      = 300,
    fire:                      i16      = -20,
    on_ground:                 bool     = true,
    invulnerable:              bool     = false,
    portal_cooldown:           i32      = 0,
    data_version:              i32      = 5023,
    upgraded_from_legacy_uuid: bool     = false,
    dim:                       i32      = 0,
}

// Canonical Java 26.3 (DataVersion 5023) BlockEntity persistence record.
struct BlockEntityPersistData {
    id:              u8[..64]  = "",
    x:               i32       = 0,
    y:               i32       = 0,
    z:               i32       = 0,
    keep_packed:     bool      = false,
    has_components:  bool      = false,
    components_snbt: u8[..512] = "",
    data_version:    i32       = 5023,
    dim:             i32       = 0,
}

fn copy_to_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn copy_to_512(dst: u8[..512]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 512 { src.len } else { 512 };
    for i in n { dst.push(src[i]); }
}

// Convert 16-byte RFC 4122 big-endian UUID to Minecraft 1.16+/26.3 [I; a, b, c, d] int-array.
fn uuid_bytes_to_ints(raw: const u8[16]) -> i32[4] {
    let a, _ = binary::read_i32be(raw, 0);
    let b, _ = binary::read_i32be(raw, 4);
    let c, _ = binary::read_i32be(raw, 8);
    let d, _ = binary::read_i32be(raw, 12);
    return [a, b, c, d];
}

// Convert Minecraft [I; a, b, c, d] int-array back to 16-byte RFC 4122 big-endian UUID.
fn uuid_ints_to_bytes(ints: const i32[4]) -> u8[16] {
    var out: u8[16] = [0; 16];
    for idx in 4 {
        let u = ints[idx] as! u32;
        let base = idx * 4;
        out[base] = ((u >> 24) & 0xFF) as u8;
        out[base + 1] = ((u >> 16) & 0xFF) as u8;
        out[base + 2] = ((u >> 8) & 0xFF) as u8;
        out[base + 3] = (u & 0xFF) as u8;
    }
    return out;
}

// One-way upgrade from pre-1.16 UUIDMost/UUIDLeast longs to canonical [I; a, b, c, d].
fn upgrade_legacy_uuid_most_least(most: i64, least: i64) -> i32[4] {
    let um = most as! u64;
    let ul = least as! u64;
    let a = ((um >> 32) & 0xFFFFFFFF) as! i32;
    let b = (um & 0xFFFFFFFF) as! i32;
    let c = ((ul >> 32) & 0xFFFFFFFF) as! i32;
    let d = (ul & 0xFFFFFFFF) as! i32;
    return [a, b, c, d];
}

// Evaluate DataVersion policy against Java 26.3 (DataVersion 5023).
// - dv == 5023: Current
// - dv > 5023: RefuseFuture (fail-closed, never downgrade or overwrite)
// - dv < DATA_VERSION_MIN_UPGRADEABLE (1451): RefuseTooOld (fail-closed)
// - 1451 <= dv < 5023: UpgradeOneWay if allow_one_way_upgrade else RefuseTooOld
fn evaluate_data_version(dv: i32, allow_one_way_upgrade: bool, err_out: u8[>..]&) -> UpgradeDecision {
    if dv == DATA_VERSION_26_3 {
        return UpgradeDecision.Current;
    }
    if dv > DATA_VERSION_26_3 {
        format(
            err_out,
            "refused future save DataVersion ",
            dv,
            " > supported ",
            DATA_VERSION_26_3,
            " (Minecraft ",
            MC_VERSION_26_3,
            ")",
        );
        return UpgradeDecision.RefuseFuture;
    }
    if dv < DATA_VERSION_MIN_UPGRADEABLE {
        format(
            err_out,
            "refused unsupported legacy DataVersion ",
            dv,
            " < minimum upgradeable ",
            DATA_VERSION_MIN_UPGRADEABLE,
            " (target ",
            DATA_VERSION_26_3,
            ")",
        );
        return UpgradeDecision.RefuseTooOld;
    }
    if !allow_one_way_upgrade {
        format(
            err_out,
            "refused old DataVersion ",
            dv,
            " != ",
            DATA_VERSION_26_3,
            " (one-way upgrade disabled)",
        );
        return UpgradeDecision.RefuseTooOld;
    }
    return UpgradeDecision.UpgradeOneWay;
}

fn has_colon_namespace(s: const u8[:]) -> bool {
    if s.len < 3 { return false; }
    var colon_idx: i64 = -1;
    for i in s.len {
        if s[i] == ':' {
            if colon_idx >= 0 { return false; }
            colon_idx = i;
        }
    }
    return colon_idx > 0 && colon_idx + 1 < s.len;
}

fn validate_entity_persist(e: EntityPersistData&, err_out: u8[>..]&) -> bool {
    if !has_colon_namespace(e.id) {
        err_out.append("entity id must be a valid namespaced identifier");
        return false;
    }
    for i in 3 {
        if !is_finite(e.pos[i]) {
            err_out.append("entity Pos contains non-finite double");
            return false;
        }
        if !is_finite(e.motion[i]) {
            err_out.append("entity Motion contains non-finite double");
            return false;
        }
    }
    for i in 2 {
        if !is_finite(e.rotation[i]) {
            err_out.append("entity Rotation contains non-finite float");
            return false;
        }
    }
    if !is_finite(e.health) || e.health < 0.0 {
        err_out.append("entity Health must be finite and >= 0");
        return false;
    }
    if e.data_version > DATA_VERSION_26_3 {
        format(err_out, "entity DataVersion ", e.data_version, " > ", DATA_VERSION_26_3);
        return false;
    }
    return true;
}

fn validate_block_entity_persist(be: BlockEntityPersistData&, err_out: u8[>..]&) -> bool {
    if !has_colon_namespace(be.id) {
        err_out.append("block entity id must be a valid namespaced identifier");
        return false;
    }
    if be.y < -2048 || be.y > 2048 {
        err_out.append("block entity y coordinate out of valid world bounds");
        return false;
    }
    if be.data_version > DATA_VERSION_26_3 {
        format(err_out, "block entity DataVersion ", be.data_version, " > ", DATA_VERSION_26_3);
        return false;
    }
    return true;
}

fn upgrade_entity_persist_one_way(
    e:             EntityPersistData&,
    allow_upgrade: bool,
    err_out:       u8[>..]&,
) -> UpgradeResult {
    let src_dv = e.data_version;
    let dec = evaluate_data_version(src_dv, allow_upgrade, err_out);
    var res = UpgradeResult {
        decision:       dec,
        source_version: src_dv,
        target_version: DATA_VERSION_26_3,
        upgraded:       false,
        ok:             false,
    };
    if dec == UpgradeDecision.RefuseFuture || dec == UpgradeDecision.RefuseTooOld {
        return res;
    }
    if !validate_entity_persist(e, err_out) {
        return res;
    }
    if dec == UpgradeDecision.UpgradeOneWay {
        e.data_version = DATA_VERSION_26_3;
        res.upgraded = true;
    }
    res.ok = true;
    return res;
}

fn upgrade_block_entity_persist_one_way(
    be:            BlockEntityPersistData&,
    allow_upgrade: bool,
    err_out:       u8[>..]&,
) -> UpgradeResult {
    let src_dv = be.data_version;
    let dec = evaluate_data_version(src_dv, allow_upgrade, err_out);
    var res = UpgradeResult {
        decision:       dec,
        source_version: src_dv,
        target_version: DATA_VERSION_26_3,
        upgraded:       false,
        ok:             false,
    };
    if dec == UpgradeDecision.RefuseFuture || dec == UpgradeDecision.RefuseTooOld {
        return res;
    }
    if !validate_block_entity_persist(be, err_out) {
        return res;
    }
    if dec == UpgradeDecision.UpgradeOneWay {
        be.data_version = DATA_VERSION_26_3;
        res.upgraded = true;
    }
    res.ok = true;
    return res;
}

const UP_JSON_INT_MISSING:      i32 = 0;
const UP_JSON_INT_OK:           i32 = 1;
const UP_JSON_INT_OVERFLOW_POS: i32 = 2;
const UP_JSON_INT_OVERFLOW_NEG: i32 = 3;
const UP_JSON_INT_MALFORMED:    i32 = 4;

fn up_is_json_ws(b: u8) -> bool {
    return b == ' ' || b == '\t' || b == '\r' || b == '\n';
}

fn up_is_json_delim(b: u8) -> bool {
    return up_is_json_ws(b) || b == ',' || b == '}' || b == ']';
}

fn find_json_key_pos(text: const u8[:], key: const u8[:]) -> i64 {
    var needle: u8[>..] = [];
    format(needle, "\"", key, "\":");
    if text.len < needle.len { return -1; }
    var i: i64 = 0;
    while i + needle.len <= text.len {
        if text[i..i + needle.len] == needle {
            var pos = i + needle.len;
            while pos < text.len && up_is_json_ws(text[pos]) { pos++; }
            return pos;
        }
        i++;
    }
    return -1;
}

fn extract_i64_field_checked(text: const u8[:], key: const u8[:]) -> i64, i32 {
    var pos = find_json_key_pos(text, key);
    if pos < 0 { return 0, UP_JSON_INT_MISSING; }
    var neg = false;
    if pos < text.len && text[pos] == '-' {
        neg = true;
        pos++;
    }
    var acc: u64 = 0;
    let limit: u64 = if neg { 9223372036854775808 } else { 9223372036854775807 };
    var digits:   i64  = 0;
    var overflow: bool = false;
    while pos < text.len && text[pos] >= '0' && text[pos] <= '9' {
        let c = text[pos];
        let digit: u64 = c - '0';
        if !overflow {
            if acc > (limit - digit) / 10 {
                overflow = true;
            } else {
                acc = acc * 10 + digit;
            }
        }
        digits++;
        pos++;
    }
    if digits == 0 { return 0, UP_JSON_INT_MALFORMED; }
    if pos < text.len && !up_is_json_delim(text[pos]) { return 0, UP_JSON_INT_MALFORMED; }
    if overflow {
        if neg { return (-9223372036854775807) - 1, UP_JSON_INT_OVERFLOW_NEG; }
        return 9223372036854775807, UP_JSON_INT_OVERFLOW_POS;
    }
    if neg {
        if acc == 9223372036854775808 { return (-9223372036854775807) - 1, UP_JSON_INT_OK; }
        return -(acc as! i64), UP_JSON_INT_OK;
    }
    return acc as! i64, UP_JSON_INT_OK;
}

fn extract_i64_field(text: const u8[:], key: const u8[:], fallback: i64) -> i64 {
    let val, status = extract_i64_field_checked(text, key);
    if status != UP_JSON_INT_OK { return fallback; }
    return val;
}

fn extract_bool_field(text: const u8[:], key: const u8[:], fallback: bool) -> bool {
    let pos = find_json_key_pos(text, key);
    if pos < 0 { return fallback; }
    if pos + 4 <= text.len && text[pos..pos + 4] == "true" { return true; }
    if pos + 5 <= text.len && text[pos..pos + 5] == "false" { return false; }
    return fallback;
}

fn extract_array_slice(text: const u8[:], key: const u8[:]) -> const u8[:], bool {
    var pos = find_json_key_pos(text, key);
    if pos < 0 || pos >= text.len || text[pos] != '[' { return text[..0], false; }
    let start = pos;
    while pos < text.len && text[pos] != ']' { pos++; }
    if pos >= text.len { return text[..0], false; }
    return text[start..pos + 1], true;
}

fn contains_subslice(haystack: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if haystack.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= haystack.len {
        if haystack[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

// One-way upgrade of a level.json payload to DataVersion 5023 (Java 26.3).
// - Future dataVersion (> 5023) or positive i64 overflow: refused fail-closed, out_json untouched.
// - Explicit ancient/negative dataVersion (< 1451), negative overflow, or malformed dataVersion: refused fail-closed, out_json untouched.
// - Legacy missing dataVersion key or 1451 <= dv < 5023: upgraded one-way if allow_one_way_upgrade, else refused.
// - Current dataVersion == 5023: passes through cleanly without marking upgraded.
fn upgrade_level_meta_json(
    raw_json:              const u8[:],
    allow_one_way_upgrade: bool,
    out_json:              u8[>..]&,
    err_out:               u8[>..]&,
) -> UpgradeResult {
    let raw_dv, dv_status = extract_i64_field_checked(raw_json, "dataVersion");
    let dv32: i32 = if dv_status == UP_JSON_INT_MISSING || dv_status == UP_JSON_INT_MALFORMED {
        -1
    } else if dv_status == UP_JSON_INT_OVERFLOW_POS || raw_dv > 2147483647 {
        2147483647 as i32
    } else if dv_status == UP_JSON_INT_OVERFLOW_NEG || raw_dv < -2147483648 {
        -2147483648 as i32
    } else {
        raw_dv as i32
    };

    var dec = UpgradeDecision.Current;
    if dv_status == UP_JSON_INT_MISSING {
        if allow_one_way_upgrade {
            dec = UpgradeDecision.UpgradeOneWay;
        } else {
            err_out.append("refused legacy save without dataVersion (one-way upgrade disabled)");
            dec = UpgradeDecision.RefuseTooOld;
        }
    } else if dv_status == UP_JSON_INT_OVERFLOW_POS {
        format(
            err_out,
            "refused future save DataVersion overflow > supported ",
            DATA_VERSION_26_3,
            " (Minecraft ",
            MC_VERSION_26_3,
            ")",
        );
        dec = UpgradeDecision.RefuseFuture;
    } else if dv_status == UP_JSON_INT_OVERFLOW_NEG {
        format(
            err_out,
            "refused unsupported legacy DataVersion underflow < minimum upgradeable ",
            DATA_VERSION_MIN_UPGRADEABLE,
            " (target ",
            DATA_VERSION_26_3,
            ")",
        );
        dec = UpgradeDecision.RefuseTooOld;
    } else if dv_status == UP_JSON_INT_MALFORMED {
        err_out.append("refused corrupt save with malformed dataVersion");
        dec = UpgradeDecision.RefuseTooOld;
    } else {
        dec = evaluate_data_version(dv32, allow_one_way_upgrade, err_out);
    }

    var res = UpgradeResult {
        decision:       dec,
        source_version: dv32,
        target_version: DATA_VERSION_26_3,
        upgraded:       false,
        ok:             false,
    };
    if dec == UpgradeDecision.RefuseFuture || dec == UpgradeDecision.RefuseTooOld {
        return res;
    }

    let seed = extract_i64_field(raw_json, "seed", 0);
    let dt1 = extract_i64_field(raw_json, "dayTime", -1);
    let daytime = if dt1 >= 0 { dt1 } else { extract_i64_field(raw_json, "daytime", 6000) };
    let raining = extract_bool_field(raw_json, "raining", false);
    let thundering = extract_bool_field(raw_json, "thundering", false);
    let hist_slice, has_hist = extract_array_slice(raw_json, "versionHistory");

    out_json.clear();
    format(out_json, "{\"dataVersion\":", DATA_VERSION_26_3, ",\"minecraftVersion\":\"", MC_VERSION_26_3, "\",\"versionHistory\":");
    if has_hist && hist_slice.len >= 2 {
        if contains_subslice(hist_slice, "\"26.3\"") {
            out_json.append(hist_slice);
        } else if hist_slice.len == 2 {
            out_json.append("[\"26.3\"]");
        } else {
            out_json.append(hist_slice[..hist_slice.len - 1]);
            out_json.append(",\"26.3\"]");
        }
    } else if dec == UpgradeDecision.UpgradeOneWay {
        if dv_status == UP_JSON_INT_MISSING {
            out_json.append("[\"pre-5023\",\"26.3\"]");
        } else {
            format(out_json, "[\"dv-", dv32, "\",\"26.3\"]");
        }
    } else {
        out_json.append("[\"26.3\"]");
    }

    out_json.append(",\"raining\":");
    out_json.append(if raining { "true" } else { "false" });
    out_json.append(",\"thundering\":");
    out_json.append(if thundering { "true" } else { "false" });
    format(out_json, ",\"dayTime\":", daytime);
    if seed != 0 {
        format(out_json, ",\"seed\":", seed);
    }
    out_json.push('}');

    res.upgraded = dec == UpgradeDecision.UpgradeOneWay;
    res.ok = true;
    return res;
}
