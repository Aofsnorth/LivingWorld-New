// Bedrock manifest parsing and filesystem/archive resource pack loaders.
namespace resourcepack;

import std;
import os;
import core.logging;
import protocol.resourcepack.registry;
import protocol.resourcepack.zip;

const VERSION_PART_MAX:        i32 = 2147483647;
const PACK_CANONICAL_UUID_LEN: i64 = 36;

// Extracts the first `"uuid": "<value>"` string value from a Bedrock manifest.json buffer.
fn extract_manifest_uuid(json: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    let key = "\"uuid\"";
    if json.len < key.len + 4 { return false; }
    var i: i64 = 0;
    while i + key.len < json.len {
        if json[i..i + key.len] == key {
            var j = i + key.len;
            while j < json.len && (json[j] == ' ' || json[j] == '\t' || json[j] == '\r' || json[j] == '\n' || json[j] == ':') {
                j++;
            }
            if j < json.len && json[j] == '"' {
                j++;
                let start = j;
                while j < json.len && json[j] != '"' { j++; }
                if j > start && (j - start) <= PACK_UUID_CAP {
                    out.append(json[start..j]);
                    return true;
                }
            }
        }
        i++;
    }
    return false;
}

// Extracts the first `"version": [maj, min, pat]` array as `"maj.min.pat"` from manifest.json.
fn extract_manifest_version(json: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    let key = "\"version\"";
    if json.len < key.len + 5 { return false; }
    var i: i64 = 0;
    while i + key.len < json.len {
        if json[i..i + key.len] == key {
            var j = i + key.len;
            while j < json.len && json[j] != '[' && json[j] != '\n' { j++; }
            if j < json.len && json[j] == '[' {
                j++;
                var nums: i32[3] = [1, 0, 0];
                var nidx: i64    = 0;
                while j < json.len && json[j] != ']' && nidx < 3 {
                    if json[j] >= '0' && json[j] <= '9' {
                        var v: i32 = 0;
                        while j < json.len && json[j] >= '0' && json[j] <= '9' {
                            let d: i32 = json[j] - '0';
                            if v > (VERSION_PART_MAX - d) / 10 { return false; }
                            v = v * 10 + d;
                            j++;
                        }
                        nums[nidx] = v;
                        nidx++;
                    } else {
                        j++;
                    }
                }
                if nidx == 3 {
                    format(out, nums[0], ".", nums[1], ".", nums[2]);
                    return true;
                }
            }
        }
        i++;
    }
    return false;
}

// Reads a file into `out` without allocating more than `max_bytes + 1` bytes.
// Probes one byte past `max_bytes` first so oversized files are rejected before allocation.
// Returns `ok, oversized`, where `oversized` is true when the file exceeds `max_bytes`.
fn read_file_bounded(path: const u8[:], max_bytes: i64, out: u8[>..]&) -> bool, bool {
    out.clear();
    if max_bytes <= 0 || !file_exists(path) { return false, false; }
    var probe: u8[>..] = [];
    if read_file(path, max_bytes, 1, probe) > 0 { return false, true; }
    let n = read_file(path, 0, max_bytes + 1, out);
    if n > max_bytes || out.len > max_bytes {
        out.clear();
        return false, true;
    }
    if n <= 0 || out.len <= 0 {
        out.clear();
        return false, false;
    }
    return true, false;
}

// Loads a Bedrock resource pack directory (containing `manifest.json`), packages it into an
// in-memory ZIP archive, and registers it in `reg` (with empty URL so only Bedrock serves it).
// Returns false safely when the directory or manifest is absent.
fn load_bedrock_pack_dir(reg: Registry&, dir_path: const u8[:], mandatory: bool, subpack: const u8[:] = "") -> bool {
    var mpath: u8[>..] = [];
    format(mpath, dir_path, "/manifest.json");
    var mjson: u8[>..] = [];
    let ok, _ = read_file_bounded(mpath, MAX_MANIFEST_DECOMPRESS_BYTES, mjson);
    if !ok { return false; }
    if manifest_has_quarantined_uuid(mjson) { return false; }
    var uuid: u8[>..] = [];
    if !extract_manifest_uuid(mjson, uuid) { return false; }
    if is_reserved_cooldown_uuid(uuid) { return false; }
    let _, valid_uuid = parse_uuid_bytes(uuid);
    if !valid_uuid { return false; }
    if find_by_uuid(reg, uuid) >= 0 { return true; }
    var ver: u8[>..] = [];
    if !extract_manifest_version(mjson, ver) {
        ver.append("1.0.0");
    }
    var zip_bytes: u8[>..] = [];
    if !pack_dir_to_zip(dir_path, zip_bytes) || zip_bytes.len == 0 { return false; }
    if zip_bytes.len > MAX_PACK_ARCHIVE_BYTES {
        var msg: u8[>..] = [];
        format(
            msg, "Rejecting oversized Bedrock pack archive ", dir_path,
            " (", zip_bytes.len, " > ", MAX_PACK_ARCHIVE_BYTES, " bytes)",
        );
        logging::warn("resourcepack", msg);
        return false;
    }
    register_bytes(reg, uuid, ver, zip_bytes, mandatory, subpack);
    return true;
}

fn ends_with_ci(s: const u8[:], suffix_lower: const u8[:]) -> bool {
    if s.len < suffix_lower.len { return false; }
    let off = s.len - suffix_lower.len;
    for i in suffix_lower.len {
        var c = s[off + i];
        if c >= 'A' && c <= 'Z' {
            c = c - 'A' + 'a';
        }
        if c != suffix_lower[i] { return false; }
    }
    return true;
}

// Loads a pre-packaged Bedrock `.zip` or `.mcpack` resource pack archive, extracts its
// UUID and version from `manifest.json`, and registers its raw ZIP bytes for chunked
// Bedrock serving. Returns false safely if missing or invalid.
fn load_bedrock_pack_zip(reg: Registry&, file_path: const u8[:], mandatory: bool, subpack: const u8[:] = "") -> bool {
    var zip_bytes: u8[>..] = [];
    let ok, oversized = read_file_bounded(file_path, MAX_PACK_ARCHIVE_BYTES, zip_bytes);
    if oversized {
        var msg: u8[>..] = [];
        format(
            msg, "Rejecting oversized Bedrock pack archive ", file_path,
            " (> ", MAX_PACK_ARCHIVE_BYTES, " bytes)",
        );
        logging::warn("resourcepack", msg);
        return false;
    }
    if !ok || zip_bytes.len < ZIP_EOCD_MIN_LEN { return false; }
    var mjson: u8[>..] = [];
    if !extract_zip_manifest(zip_bytes, mjson) { return false; }
    if manifest_has_quarantined_uuid(mjson) { return false; }
    var uuid: u8[>..] = [];
    if !extract_manifest_uuid(mjson, uuid) { return false; }
    if is_reserved_cooldown_uuid(uuid) { return false; }
    let _, valid_uuid = parse_uuid_bytes(uuid);
    if !valid_uuid { return false; }
    if find_by_uuid(reg, uuid) >= 0 { return true; }
    var ver: u8[>..] = [];
    if !extract_manifest_version(mjson, ver) {
        ver.append("1.0.0");
    }
    register_bytes(reg, uuid, ver, zip_bytes, mandatory, subpack);
    return true;
}

// Unified Bedrock pack loader: accepts either an unpacked pack directory (containing
// `manifest.json`) or a pre-packaged `.zip` / `.mcpack` archive.
fn load_bedrock_pack(reg: Registry&, path: const u8[:], mandatory: bool, subpack: const u8[:] = "") -> bool {
    if is_dir(path) {
        return load_bedrock_pack_dir(reg, path, mandatory, subpack);
    }
    if ends_with_ci(path, ".zip") || ends_with_ci(path, ".mcpack") {
        return load_bedrock_pack_zip(reg, path, mandatory, subpack);
    }
    return false;
}

// Scans a root directory (e.g. `packs/`) and loads every valid Bedrock folder pack,
// `.zip`, or `.mcpack` archive found at the top level. Returns the number of packs loaded.
fn load_bedrock_packs_root(reg: Registry&, packs_dir: const u8[:], mandatory: bool) -> i64 {
    if !is_dir(packs_dir) { return 0; }
    var listing: u8[>..] = [];
    if !list_dir(packs_dir, listing) { return 0; }
    var loaded: i64 = 0;
    var start:  i64 = 0;
    for i in listing.len + 1 {
        if i == listing.len || listing[i] == '\n' {
            if i == start {
                start = i + 1;
                continue;
            }
            let name = listing[start..i];
            start = i + 1;
            if name == "." || name == ".." { continue; }
            var full: u8[>..] = [];
            format(full, packs_dir, "/", name);
            if load_bedrock_pack(reg, full, mandatory) {
                loaded++;
            }
        }
    }
    return loaded;
}

// Returns true when `uuid` is an exact 36-character canonical hyphenated UUID (8-4-4-4-12).
fn is_canonical_uuid_str(uuid: const u8[:]) -> bool {
    if uuid.len != PACK_CANONICAL_UUID_LEN { return false; }
    for i in PACK_CANONICAL_UUID_LEN {
        if i == 8 || i == 13 || i == 18 || i == 23 {
            if uuid[i] != '-' { return false; }
        } else if hex_nibble(uuid[i]) < 0 {
            return false;
        }
    }
    return true;
}

// Builds `<base_url>/resourcepacks/<uuid>.mcpack` (trimming trailing slashes on `base_url`)
// and validates that the result is a safe HTTP/HTTPS URL fitting `PACK_URL_CAP`.
fn build_bedrock_http_url(base_url: const u8[:], uuid: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var end = base_url.len;
    while end > 0 && base_url[end - 1] == '/' { end--; }
    if end == 0 || !is_canonical_uuid_str(uuid) { return false; }
    let clean_base = base_url[..end];
    if !is_valid_http_url(clean_base) { return false; }
    for i in clean_base.len {
        if clean_base[i] == '?' || clean_base[i] == '#' { return false; }
    }
    format(out, clean_base, "/resourcepacks/", uuid, ".mcpack");
    if !is_valid_http_url(out) {
        out.clear();
        return false;
    }
    return true;
}

// Returns true when any registered Java or Bedrock pack carries in-memory archive bytes
// eligible for local HTTP download.
fn has_hostable_http_pack(reg: Registry&) -> bool {
    for pack in reg.packs {
        if pack.data_len > 0 && pack.data_offset >= 0 && pack.data_offset <= reg.blob.len - pack.data_len {
            return true;
        }
    }
    return false;
}

// Populates `pk.url` with `<base_url>/resourcepacks/<uuid>.mcpack` for loaded Bedrock and
// crossplay packs (`!java_only`, `data_len > 0`) that have no explicit `url` yet.
// Call after the local HTTP pack server starts; Bedrock clients fall back to RakNet/NetherNet
// `ResourcePackChunkRequest` automatically if the HTTP URL is unreachable.
fn assign_bedrock_http_urls(reg: Registry&, base_url: const u8[:]) -> i64 {
    if base_url.len == 0 { return 0; }
    var assigned: i64     = 0;
    var url:      u8[>..] = [];
    for i in reg.packs.len {
        let dl = reg.packs[i].data_len;
        let doff = reg.packs[i].data_offset;
        if reg.packs[i].java_only || dl <= 0 || doff < 0 || doff > reg.blob.len - dl || reg.packs[i].url.len > 0 {
            continue;
        }
        if !build_bedrock_http_url(base_url, reg.packs[i].uuid, url) { continue; }
        let entry .= reg.packs[i];
        let nurl = min(url.len, PACK_URL_CAP);
        for j in nurl { entry.url.push(url[j]); }
        assigned++;
    }
    return assigned;
}
