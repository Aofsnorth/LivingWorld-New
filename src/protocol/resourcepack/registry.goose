// Resource pack types, UUID/digest validation, quarantine guards, and chunked registry.
//
// Invariants:
// - Archives are bounded to `MAX_PACK_ARCHIVE_BYTES` (128 MiB) and served in `PACK_CHUNK_SIZE`
//   (128 KiB) chunks; `parse_uuid_bytes` requires exactly 32 hex nibbles (16 bytes).
// - Quarantined legacy cooldown HUD UUIDs (`COOLDOWN_PACK_UUID`, `COOLDOWN_MODULE_UUID`) are
//   rejected by `manifest_has_quarantined_uuid` before registration.
namespace resourcepack;

import std;
import core.net;

enum PackEdition {
    Unknown,
    Java,
    Bedrock,
}

struct ConvertReport {
    source:  PackEdition = PackEdition.Unknown,
    target:  PackEdition = PackEdition.Unknown,
    copied:  i64         = 0,
    skipped: i64         = 0,
    ok:      bool        = false,
}

const MAX_PACK_ARCHIVE_BYTES: i64 = 128 * 1024 * 1024;
const MAX_PACK_TOTAL_BYTES:   i64 = 512 * 1024 * 1024; // cumulative `Registry.blob` cap across all packs
const PACK_CHUNK_SIZE:        u32 = 131072; // 128 KiB standard Bedrock pack transfer chunk size

const PACK_UUID_CAP:       i64 = 40;
const PACK_VERSION_CAP:    i64 = 16;
const PACK_SUBPACK_CAP:    i64 = 64;
const PACK_URL_CAP:        i64 = 256;
const PACK_PROMPT_CAP:     i64 = 128;
const PACK_UUID_RAW_LEN:   i64 = 16;
const PACK_SHA1_HEX_LEN:   i64 = 40;
const PACK_SHA256_HEX_LEN: i64 = 64;
const PACK_SHA256_RAW_LEN: i64 = 32;
const HTTP_SCHEME_LEN:     i64 = 7;
const HTTPS_SCHEME_LEN:    i64 = 8;
const ASCII_DEL:           u8  = 127;

// All historical LivingWorld cooldown packs share this identity. The
// renderer is quarantined until an independent native HUD transport exists.
const COOLDOWN_PACK_UUID = "7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47";
const COOLDOWN_MODULE_UUID = "3e9a1c5d-64b8-4f20-9a7e-8c1d4b6f2a93";
const BOSS_COOLDOWN_PACK_UUID = "8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51";

struct PackEntry {
    uuid:        u8[..PACK_UUID_CAP],
    version:     u8[..PACK_VERSION_CAP],
    subpack:     u8[..PACK_SUBPACK_CAP] = "",
    java_only:   bool                   = false,
    url:         u8[..PACK_URL_CAP]     = "",
    prompt:      u8[..PACK_PROMPT_CAP]  = "",
    size:        i64,
    sha256:      u8[..PACK_SHA256_HEX_LEN],
    sha256_raw:  u8[PACK_SHA256_RAW_LEN] = [0; 32],
    uuid_bytes:  u8[PACK_UUID_RAW_LEN]   = [0; 16],
    data_offset: i64                     = 0,
    data_len:    i64                     = 0,
    mandatory:   bool                    = false,
}

root struct Registry {
    packs: PackEntry[>..] = [],
    blob:  u8[>..]        = [],
}

var g_packs = Registry {};

fn hex_nibble(c: u8) -> i32 {
    if c >= '0' && c <= '9' { return c - '0'; }
    if c >= 'a' && c <= 'f' { return c - 'a' + 10; }
    if c >= 'A' && c <= 'F' { return c - 'A' + 10; }
    return -1;
}

fn parse_uuid_bytes(uuid_str: const u8[:]) -> u8[16], bool {
    var out: u8[16] = [0; 16];
    var bi:  i64    = 0;
    var hi:  i32    = -1;
    for i in uuid_str.len {
        let c = uuid_str[i];
        if c == '-' { continue; }
        let n = hex_nibble(c);
        if n < 0 { return out, false; }
        if hi < 0 {
            hi = n;
        } else {
            if bi >= PACK_UUID_RAW_LEN { return out, false; }
            out[bi] = ((hi << 4) | n) as u8;
            bi++;
            hi = -1;
        }
    }
    return out, bi == PACK_UUID_RAW_LEN && hi < 0;
}

fn hex_to_raw32(hex64: const u8[:]) -> u8[32] {
    var out: u8[32] = [0; 32];
    if hex64.len < PACK_SHA256_HEX_LEN { return out; }
    for i in PACK_SHA256_RAW_LEN {
        let hi = hex_nibble(hex64[i * 2]);
        let lo = hex_nibble(hex64[i * 2 + 1]);
        if hi >= 0 && lo >= 0 {
            out[i] = ((hi << 4) | lo) as u8;
        }
    }
    return out;
}

fn clear_packs(reg: Registry&) {
    reg.packs.clear();
    reg.blob.clear();
}

fn uuid_bytes_eq(a: u8[16], b: u8[16]) -> bool {
    for k in PACK_UUID_RAW_LEN {
        if a[k] != b[k] { return false; }
    }
    return true;
}

fn pack_blob_remaining(reg: Registry&) -> i64 {
    if reg.blob.len >= MAX_PACK_TOTAL_BYTES { return 0; }
    let rem = MAX_PACK_TOTAL_BYTES - reg.blob.len;
    return if rem < MAX_PACK_ARCHIVE_BYTES { rem } else { MAX_PACK_ARCHIVE_BYTES };
}

fn manifest_contains_uuid_ci(hay: const u8[:], uuid_str: const u8[:]) -> bool {
    let target, ok = parse_uuid_bytes(uuid_str);
    if !ok || hay.len < 32 { return false; }
    let first_hi: i32 = (target[0] >> 4) & 0x0F;
    for i in hay.len - 31 {
        if hex_nibble(hay[i]) != first_hi { continue; }
        var p = i;
        var nib:    i64 = 0;
        var dashes: i32 = 0;
        var matched = true;
        while nib < 32 {
            if p >= hay.len { matched = false; break; }
            let c = hay[p];
            p++;
            if c == '-' {
                dashes++;
                if dashes > 4 { matched = false; break; }
                continue;
            }
            let want_byte = target[nib >> 1];
            let want_u8: u8  = if (nib & 1) == 0 { (want_byte >> 4) & 0x0F } else { want_byte & 0x0F };
            let want:    i32 = want_u8;
            if hex_nibble(c) != want { matched = false; break; }
            nib++;
        }
        if matched { return true; }
    }
    return false;
}

fn manifest_has_quarantined_uuid(mjson: const u8[:]) -> bool {
    return manifest_contains_uuid_ci(mjson, COOLDOWN_PACK_UUID)
        || manifest_contains_uuid_ci(mjson, COOLDOWN_MODULE_UUID);
}

fn is_reserved_cooldown_uuid(uuid: const u8[:]) -> bool {
    let actual, valid = parse_uuid_bytes(uuid);
    if !valid { return false; }
    let exp_hdr, _ = parse_uuid_bytes(COOLDOWN_PACK_UUID);
    if uuid_bytes_eq(actual, exp_hdr) { return true; }
    let exp_mod, _ = parse_uuid_bytes(COOLDOWN_MODULE_UUID);
    return uuid_bytes_eq(actual, exp_mod);
}

fn has_boss_cooldown_pack(reg: Registry&) -> bool {
    let expected, ok = parse_uuid_bytes(BOSS_COOLDOWN_PACK_UUID);
    if !ok { return false; }
    for pack in reg.packs {
        if !pack.java_only && uuid_bytes_eq(pack.uuid_bytes, expected) { return true; }
    }
    return false;
}

fn register_pack(
    reg:       Registry&,
    uuid:      const u8[:],
    version:   const u8[:],
    url:       const u8[:],
    prompt:    const u8[:],
    data:      const u8[:],
    mandatory: bool,
    subpack:   const u8[:] = "",
) {
    let ub, ub_ok = parse_uuid_bytes(uuid);
    if !ub_ok || is_reserved_cooldown_uuid(uuid) { return; }
    if data.len > MAX_PACK_ARCHIVE_BYTES || data.len > pack_blob_remaining(reg) { return; }
    if url.len > 0 && !is_valid_http_url(url) { return; }
    let off = reg.blob.len;
    reg.blob.append(data);
    var e = PackEntry {
        uuid:        "",
        version:     "",
        url:         "",
        prompt:      "",
        size:        data.len,
        sha256:      "",
        uuid_bytes:  ub,
        data_offset: off,
        data_len:    data.len,
        mandatory:   mandatory,
    };
    let nu = min(uuid.len, PACK_UUID_CAP);
    for i in nu { e.uuid.push(uuid[i]); }
    let nv = min(version.len, PACK_VERSION_CAP);
    for i in nv { e.version.push(version[i]); }
    let nurl = min(url.len, PACK_URL_CAP);
    for i in nurl { e.url.push(url[i]); }
    let npr = min(prompt.len, PACK_PROMPT_CAP);
    for i in npr { e.prompt.push(prompt[i]); }
    for i in min(subpack.len, PACK_SUBPACK_CAP) { e.subpack.push(subpack[i]); }
    var h: u8[>..] = [];
    net::sha256_hex(data, h);
    for i in min(h.len, PACK_SHA256_HEX_LEN) {
        e.sha256.push(h[i]);
    }
    e.sha256_raw = hex_to_raw32(e.sha256);
    reg.packs.push(e);
}

fn register_bytes(
    reg:       Registry&, uuid: const u8[:], version: const u8[:], data: const u8[:],
    mandatory: bool, subpack: const u8[:] = "",
) {
    register_pack(reg, uuid, version, "", "", data, mandatory, subpack);
}

// Validates that `url` is a well-formed HTTP/HTTPS URL suitable for Java
// `CB_CFG_RESOURCE_PACK_PUSH` (scheme + non-empty host, printable ASCII, <= 256 bytes).
fn is_valid_http_url(url: const u8[:]) -> bool {
    if url.len == 0 || url.len > PACK_URL_CAP { return false; }
    var host_start: i64 = 0;
    if url.len > HTTPS_SCHEME_LEN && url[..HTTPS_SCHEME_LEN] == "https://" {
        host_start = HTTPS_SCHEME_LEN;
    } else if url.len > HTTP_SCHEME_LEN && url[..HTTP_SCHEME_LEN] == "http://" {
        host_start = HTTP_SCHEME_LEN;
    } else {
        return false;
    }
    if host_start >= url.len || url[host_start] == '/' { return false; }
    for i in url.len {
        let c = url[i];
        if c <= ' ' || c >= ASCII_DEL { return false; }
    }
    return true;
}

// Validates a 40-character hexadecimal SHA-1 digest (Java Edition resource pack hash).
fn is_valid_sha1_hex(hash: const u8[:]) -> bool {
    if hash.len != PACK_SHA1_HEX_LEN { return false; }
    for i in hash.len {
        if hex_nibble(hash[i]) < 0 { return false; }
    }
    return true;
}

// Validates a 64-character hexadecimal SHA-256 digest (Bedrock pack integrity hash).
fn is_valid_sha256_hex(hash: const u8[:]) -> bool {
    if hash.len != PACK_SHA256_HEX_LEN { return false; }
    for i in hash.len {
        if hex_nibble(hash[i]) < 0 { return false; }
    }
    return true;
}

// Validates Java Edition resource pack configuration: requires a valid HTTP/HTTPS URL
// and either an empty hash (client skips SHA-1 verification) or a 40-char hex SHA-1.
fn validate_java_pack_config(url: const u8[:], sha1_hex: const u8[:]) -> bool {
    if !is_valid_http_url(url) { return false; }
    if sha1_hex.len > 0 && !is_valid_sha1_hex(sha1_hex) { return false; }
    return true;
}

// Validates and registers a Java Edition HTTP resource pack entry (no in-memory ZIP blob).
// `sha1_hex` is normalized to lowercase and stored in `PackEntry.sha256` for
// `CB_CFG_RESOURCE_PACK_PUSH`. Returns false if UUID, URL, or SHA-1 is invalid.
fn register_java_pack(
    reg:       Registry&,
    uuid:      const u8[:],
    version:   const u8[:],
    url:       const u8[:],
    sha1_hex:  const u8[:],
    prompt:    const u8[:],
    mandatory: bool,
) -> bool {
    let ub, ub_ok = parse_uuid_bytes(uuid);
    if !ub_ok || is_reserved_cooldown_uuid(uuid) { return false; }
    if !validate_java_pack_config(url, sha1_hex) { return false; }
    if find_by_uuid_bytes(reg, ub) >= 0 { return true; }

    var e = PackEntry {
        uuid:        "",
        version:     "",
        url:         "",
        prompt:      "",
        java_only:   true,
        size:        0,
        sha256:      "",
        uuid_bytes:  ub,
        data_offset: reg.blob.len,
        data_len:    0,
        mandatory:   mandatory,
    };
    let nu = min(uuid.len, PACK_UUID_CAP);
    for i in nu { e.uuid.push(uuid[i]); }
    let nv = min(version.len, PACK_VERSION_CAP);
    for i in nv { e.version.push(version[i]); }
    let nurl = min(url.len, PACK_URL_CAP);
    for i in nurl { e.url.push(url[i]); }
    let npr = min(prompt.len, PACK_PROMPT_CAP);
    for i in npr { e.prompt.push(prompt[i]); }
    for i in sha1_hex.len {
        let c = sha1_hex[i];
        if c >= 'A' && c <= 'F' {
            e.sha256.push(c - 'A' + 'a');
        } else {
            e.sha256.push(c);
        }
    }
    reg.packs.push(e);
    return true;
}

fn find_by_uuid(reg: Registry&, uuid: const u8[:]) -> i64 {
    for i in reg.packs.len {
        if reg.packs[i].uuid == uuid { return i; }
    }
    return -1;
}

fn find_by_uuid_bytes(reg: Registry&, uuid_bytes: u8[16]) -> i64 {
    for i in reg.packs.len {
        if uuid_bytes_eq(reg.packs[i].uuid_bytes, uuid_bytes) { return i; }
    }
    return -1;
}

// Matches either "<uuid>" or "<uuid>_<version>" (Bedrock ResourcePackChunkRequest / Downloading format).
fn bedrock_stack_info(reg: Registry&) -> i64, bool {
    var count = 0;
    var mandatory = false;
    for pack in reg.packs {
        if pack.java_only { continue; }
        count++;
        mandatory = mandatory || pack.mandatory;
    }
    return count, mandatory;
}

fn match_pack_id_split(reg: Registry&, pack_id: const u8[:], split_at: i64) -> i64 {
    let want_uuid = if split_at >= 0 { pack_id[..split_at] } else { pack_id };
    for i in reg.packs.len {
        if !reg.packs[i].java_only && reg.packs[i].uuid == want_uuid {
            if split_at < 0 || pack_id[split_at + 1..] == reg.packs[i].version { return i; }
        }
    }
    let ub, ok_u = parse_uuid_bytes(want_uuid);
    if ok_u {
        for i in reg.packs.len {
            if reg.packs[i].java_only { continue; }
            if uuid_bytes_eq(reg.packs[i].uuid_bytes, ub)
                && (split_at < 0 || pack_id[split_at + 1..] == reg.packs[i].version) {
                return i;
            }
        }
    }
    return -1;
}

fn find_by_pack_id(reg: Registry&, pack_id: const u8[:]) -> i64 {
    var first_split: i64 = -1;
    var last_split:  i64 = -1;
    for i in pack_id.len {
        if pack_id[i] == '_' {
            if first_split < 0 { first_split = i; }
            last_split = i;
        }
    }
    let idx = match_pack_id_split(reg, pack_id, last_split);
    if idx >= 0 || first_split == last_split { return idx; }
    return match_pack_id_split(reg, pack_id, first_split);
}

fn chunk_count(size: i64, chunk_sz: u32) -> u32 {
    if size <= 0 { return 0; }
    let cs: i64 = if chunk_sz == 0 { PACK_CHUNK_SIZE } else { chunk_sz };
    let cnt = (size - 1) / cs + 1;
    if cnt > 0xFFFFFFFF { return 0xFFFFFFFF; }
    return cnt as u32;
}

fn slice_chunk(reg: Registry&, idx: i64, chunk_index: u32, chunk_sz: u32, out: u8[>..]&) -> u64, bool {
    if idx < 0 || idx >= reg.packs.len { return 0, false; }
    let e = reg.packs[idx];
    if e.data_len <= 0 || e.data_offset < 0 { return 0, false; }
    let cs: i64 = if chunk_sz == 0 { PACK_CHUNK_SIZE } else { chunk_sz };
    let ci: i64 = chunk_index;
    if ci > (e.data_len - 1) / cs { return 0, false; }
    let rel_off = ci * cs;
    if rel_off < 0 || rel_off >= e.data_len { return 0, false; }
    let rem = e.data_len - rel_off;
    let take = if rem < cs { rem } else { cs };
    if e.data_offset > reg.blob.len || rel_off > reg.blob.len - e.data_offset { return 0, false; }
    let abs_start = e.data_offset + rel_off;
    if take > reg.blob.len - abs_start { return 0, false; }
    out.append(reg.blob[abs_start..(abs_start + take)]);
    return rel_off as u64, true;
}
