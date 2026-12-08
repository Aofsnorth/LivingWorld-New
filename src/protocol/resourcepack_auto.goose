// Discover local packs once at startup and register edition-specific downloads.
namespace resourcepack;

import std;
import os;
import core.auth;
import core.config;
import core.logging;
import core.net;
import gameplay.combat;
import protocol.resourcepack;
import protocol.resourcepack_archive;
import protocol.resourcepack_cooldown;
import protocol.resourcepack_http;

fn read_pack_archive_bounded(path: const u8[:], max_bytes: i64, out: u8[>..]&) -> bool {
    out.clear();
    if max_bytes <= 0 { return false; }
    let cap = if max_bytes < MAX_PACK_ARCHIVE_BYTES { max_bytes } else { MAX_PACK_ARCHIVE_BYTES };
    if is_dir(path) {
        if detect_dir(path) == PackEdition.Unknown { return false; }
        if !pack_dir_to_zip(path, out) || out.len == 0 || out.len > cap {
            out.clear();
            return false;
        }
        return true;
    }
    if !ends_with_ci(path, ".zip") && !ends_with_ci(path, ".mcpack") { return false; }
    if !file_exists(path) { return false; }
    var probe: u8[>..] = [];
    if read_file(path, cap, 1, probe) > 0 { return false; }
    let n = read_file(path, 0, cap + 1, out);
    if n <= 0 || n > cap || out.len > cap {
        out.clear();
        return false;
    }
    return true;
}

fn read_pack_archive(path: const u8[:], out: u8[>..]&) -> bool {
    return read_pack_archive_bounded(path, MAX_PACK_ARCHIVE_BYTES, out);
}

fn register_native_bedrock_zip(
    reg: Registry&, archive: const u8[:], subpack: const u8[:], required: bool, base_url: const u8[:] = "",
) -> bool {
    if archive.len <= 0 || archive.len > MAX_PACK_ARCHIVE_BYTES { return false; }
    var manifest: u8[>..] = [];
    var uuid:     u8[>..] = [];
    var version:  u8[>..] = [];
    if !extract_zip_manifest(archive, manifest) || !extract_manifest_uuid(manifest, uuid) { return false; }
    let ub, valid_uuid = parse_uuid_bytes(uuid);
    if !valid_uuid || is_reserved_cooldown_uuid(uuid) || manifest_has_quarantined_uuid(manifest) { return false; }
    if find_by_uuid_bytes(reg, ub) >= 0 { return true; }
    if archive.len > pack_blob_remaining(reg) { return false; }
    if !extract_manifest_version(manifest, version) { return false; }
    var url: u8[>..] = [];
    if base_url.len > 0 && build_bedrock_http_url(base_url, uuid, url) {
        register_pack(reg, uuid, version, url, "", archive, required, subpack);
    } else {
        register_bytes(reg, uuid, version, archive, required, subpack);
    }
    return true;
}

fn register_hosted_java_zip(reg: Registry&, archive: const u8[:], base_url: const u8[:], required: bool) -> bool {
    if archive.len <= 0 || archive.len > MAX_PACK_ARCHIVE_BYTES { return false; }
    var uuid: u8[>..] = [];
    var url:  u8[>..] = [];
    var hash: u8[>..] = [];
    content_pack_uuid(archive, 0, uuid);
    let ub, ok_u = parse_uuid_bytes(uuid);
    if !ok_u { return false; }
    if find_by_uuid_bytes(reg, ub) >= 0 { return true; }
    if archive.len > pack_blob_remaining(reg) { return false; }
    auth::sha1_hex(archive, hash);
    var trimmed_base = base_url;
    while trimmed_base.len > 0 && trimmed_base[trimmed_base.len - 1] == '/' {
        trimmed_base = trimmed_base[..trimmed_base.len - 1];
    }
    format(url, trimmed_base, "/resourcepacks/", uuid, ".zip");
    if !register_java_pack(reg, uuid, "1.0.0", url, hash, "", required) { return false; }
    let entry .= reg.packs[reg.packs.len - 1];
    entry.data_offset = reg.blob.len;
    entry.data_len = archive.len;
    entry.size = archive.len;
    reg.blob.append(archive);
    return true;
}

fn log_pack_result(path: const u8[:], edition: PackEdition, success: bool, skipped: i64 = 0) {
    var message: u8[>..] = [];
    let client: const u8[:] = if edition == PackEdition.Java { "Java" } else if edition == PackEdition.Bedrock { "Bedrock" } else { "unknown edition" };
    format(message, if success { "Ready for " } else { "Could not prepare for " }, client, ": ", path);
    if skipped > 0 { format(message, " (", skipped, " entries have no automatic mapping or could not be read)"); }
    if success { logging::info("resourcepack", message); }
    else { logging::warn("resourcepack", message); }
}

fn is_boss_cooldown_archive(archive: const u8[:]) -> bool {
    var manifest_buf: u8[>..] = [];
    var pack_uuid:    u8[>..] = [];
    if !extract_zip_manifest(archive, manifest_buf) || !extract_manifest_uuid(manifest_buf, pack_uuid) {
        return false;
    }
    let p_ub, p_ok = parse_uuid_bytes(pack_uuid);
    let b_ub, b_ok = parse_uuid_bytes(BOSS_COOLDOWN_PACK_UUID);
    return p_ok && b_ok && uuid_bytes_eq(p_ub, b_ub);
}

const RP_CACHE_DIR:    const u8[:] = ".cache/resourcepacks";
const RP_CACHE_HEADER: const u8[:] = "v2\n";

var g_rp_cache_hits:   i64 = 0;
var g_rp_cache_misses: i64 = 0;

fn rp_cache_reset_stats() {
    g_rp_cache_hits = 0;
    g_rp_cache_misses = 0;
}

fn rp_cache_paths(rel_path: const u8[:], target_tag: const u8[:], meta_out: u8[>..]&, zip_out: u8[>..]&) {
    var norm: u8[>..] = [];
    rp_normalize_rel_path(rel_path, norm);
    var key_in: u8[>..] = [];
    format(key_in, norm, "|", target_tag);
    var digest: u8[>..] = [];
    auth::sha256_raw(key_in, digest);
    let hex_digits = "0123456789abcdef";
    var stem: u8[>..] = [];
    let take = if digest.len < 8 { digest.len } else { 8 };
    for i in take {
        let b = digest[i];
        stem.push(hex_digits[(b >> 4) & 0x0F]);
        stem.push(hex_digits[b & 0x0F]);
    }
    meta_out.clear();
    zip_out.clear();
    format(meta_out, RP_CACHE_DIR, "/", stem, "_", target_tag, ".meta");
    format(zip_out, RP_CACHE_DIR, "/", stem, "_", target_tag, ".zip");
}

fn rp_cache_parse_i64_line(text: const u8[:], pos: i64&) -> i64, bool {
    var i = pos;
    if i >= text.len || text[i] == '\n' { return 0, false; }
    var acc: i64 = 0;
    while i < text.len && text[i] != '\n' {
        let ch = text[i];
        if ch < '0' || ch > '9' { return 0, false; }
        let d: i64 = ch - '0';
        if acc > (9223372036854775807 - d) / 10 { return 0, false; }
        acc = acc * 10 + d;
        i++;
    }
    if i == text.len { return 0, false; }
    pos = i + 1;
    return acc, true;
}

fn rp_cache_try_load(
    rel_path:    const u8[:],
    target_tag:  const u8[:],
    source_hash: const u8[:],
    rem_budget:  i64,
    out_zip:     u8[>..]&,
    out_skipped: i64&,
) -> bool {
    out_zip.clear();
    out_skipped = 0;
    var meta_path: u8[>..] = [];
    var zip_path:  u8[>..] = [];
    rp_cache_paths(rel_path, target_tag, meta_path, zip_path);
    if !file_exists(meta_path) || !file_exists(zip_path) { return false; }
    var meta: u8[>..] = [];
    let meta_cap = 256;
    let mn = read_file(meta_path, 0, meta_cap + 1, meta);
    let source_hash_start = RP_CACHE_HEADER.len;
    let source_hash_end = source_hash_start + PACK_SHA256_HEX_LEN;
    let zip_hash_start = source_hash_end + 1;
    let zip_hash_end = zip_hash_start + PACK_SHA256_HEX_LEN;
    if mn <= zip_hash_end || mn > meta_cap || mn != meta.len
        || meta[..source_hash_start] != RP_CACHE_HEADER
        || meta[source_hash_end] != '\n' || meta[zip_hash_end] != '\n'
        || meta[source_hash_start..source_hash_end] != source_hash {
        return false;
    }
    var pos = zip_hash_end + 1;
    let zip_size, size_ok = rp_cache_parse_i64_line(meta, pos);
    let skipped, skipped_ok = rp_cache_parse_i64_line(meta, pos);
    let cap = if rem_budget < MAX_PACK_ARCHIVE_BYTES { rem_budget } else { MAX_PACK_ARCHIVE_BYTES };
    if !size_ok || !skipped_ok || pos != meta.len || zip_size < 22 || zip_size > cap { return false; }
    let zn = read_file(zip_path, 0, zip_size + 1, out_zip);
    if zn != zip_size || out_zip.len != zip_size {
        out_zip.clear();
        return false;
    }
    if out_zip[0] != 0x50 || out_zip[1] != 0x4B || out_zip[2] != 0x03 || out_zip[3] != 0x04 {
        out_zip.clear();
        return false;
    }
    var zip_hash: u8[>..] = [];
    net::sha256_hex(out_zip, zip_hash);
    if zip_hash != meta[zip_hash_start..zip_hash_end] {
        out_zip.clear();
        return false;
    }
    out_skipped = skipped;
    return true;
}

fn rp_cache_store(
    rel_path:    const u8[:],
    target_tag:  const u8[:],
    source_hash: const u8[:],
    skipped:     i64,
    zip_bytes:   const u8[:],
) {
    if zip_bytes.len < 22 || zip_bytes.len > MAX_PACK_ARCHIVE_BYTES { return; }
    var zip_hash: u8[>..] = [];
    net::sha256_hex(zip_bytes, zip_hash);
    make_dir_all(RP_CACHE_DIR);
    var meta_path: u8[>..] = [];
    var zip_path:  u8[>..] = [];
    rp_cache_paths(rel_path, target_tag, meta_path, zip_path);
    if !write_file_atomic(zip_path, zip_bytes) { return; }
    var meta: u8[>..] = [];
    // Bind the ZIP to its metadata even if the two atomic writes are interrupted.
    format(meta, RP_CACHE_HEADER, source_hash, "\n", zip_hash, "\n", zip_bytes.len, "\n", skipped, "\n");
    let _ = write_file_atomic(meta_path, meta);
}

fn rp_convert_pack_cached(
    path:       const u8[:],
    original:   const u8[:],
    members:    const PackZipMember[:],
    source:     PackEdition,
    rem_budget: i64,
    converted:  u8[>..]&,
) -> bool, i64 {
    let target_tag = if source == PackEdition.Java { "bedrock" } else { "java" };
    var source_hash: u8[>..] = [];
    net::sha256_hex(original, source_hash);
    var skipped: i64 = 0;
    if rp_cache_try_load(path, target_tag, source_hash, rem_budget, converted, skipped) {
        g_rp_cache_hits++;
        return true, skipped;
    }
    g_rp_cache_misses++;
    let report = convert_pack_zip(original, members, source, converted);
    if report.ok {
        rp_cache_store(path, target_tag, source_hash, report.skipped, converted);
    }
    return report.ok, report.skipped;
}

fn prepare_local_pack_for_editions(
    reg:           Registry&,
    entry:         config::ResourcePackConfig,
    java_base_url: const u8[:],
    java_on:       bool,
    bedrock_on:    bool,
) {
    if entry.editions == config::PackAudience.Disabled || entry.path == COOLDOWN_PACK_PATH { return; }
    let want_java = java_on && entry.editions != config::PackAudience.Bedrock;
    let want_bedrock = bedrock_on && entry.editions != config::PackAudience.Java;
    if !want_java && !want_bedrock { return; }
    if !is_safe_rel_path(entry.path) {
        log_pack_result(entry.path, PackEdition.Unknown, false);
        return;
    }
    let rem_budget = pack_blob_remaining(reg);
    var original: u8[>..]            = [];
    var members:  PackZipMember[>..] = [];
    if rem_budget <= 0 || !read_pack_archive_bounded(entry.path, rem_budget, original) || !index_pack_zip(original, members) {
        log_pack_result(entry.path, PackEdition.Unknown, false);
        return;
    }
    let source = pack_archive_edition(original, members);
    if source == PackEdition.Unknown {
        log_pack_result(entry.path, source, false);
        return;
    }
    // Reserved identity, including renamed copies and old versions, cannot
    // enter either edition via generic conversion/discovery.
    if is_reserved_cooldown_archive(original) { return; }

    let is_boss_cooldown_pack = is_boss_cooldown_archive(original);

    // ELM-02: Do not push Java-cooldown BossEvent UI pack under Bedrock-native combat mechanics.
    if is_boss_cooldown_pack && combat::is_bedrock_mechanics() { return; }

    if want_java && !is_boss_cooldown_pack {
        if source == PackEdition.Java {
            log_pack_result(entry.path, source, register_hosted_java_zip(reg, original, java_base_url, entry.required));
        } else {
            var converted: u8[>..] = [];
            let conv_ok, skipped = rp_convert_pack_cached(entry.path, original, members, source, pack_blob_remaining(reg), converted);
            let ok = conv_ok && register_hosted_java_zip(reg, converted, java_base_url, entry.required);
            log_pack_result(entry.path, PackEdition.Java, ok, skipped);
        }
    }
    if want_bedrock {
        let bedrock_base: const u8[:] = if pack_http_running() { java_base_url } else { "" };
        if source == PackEdition.Bedrock {
            let bed_required = entry.required || is_boss_cooldown_pack;
            log_pack_result(
                entry.path,
                source,
                register_native_bedrock_zip(reg, original, entry.subpack, bed_required, bedrock_base),
            );
        } else {
            var converted: u8[>..] = [];
            let conv_ok, skipped = rp_convert_pack_cached(entry.path, original, members, source, pack_blob_remaining(reg), converted);
            let ok = conv_ok && register_native_bedrock_zip(reg, converted, "", entry.required, bedrock_base);
            log_pack_result(entry.path, PackEdition.Bedrock, ok, skipped);
        }
    }
}

fn prepare_local_pack(reg: Registry&, entry: config::ResourcePackConfig, java_base_url: const u8[:]) {
    prepare_local_pack_for_editions(reg, entry, java_base_url, true, true);
}

fn rp_normalize_rel_path(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    var start: i64 = 0;
    while start + 1 < raw.len && raw[start] == '.' && (raw[start + 1] == '/' || raw[start + 1] == '\\') {
        start += 2;
        while start < raw.len && (raw[start] == '/' || raw[start] == '\\') { start++; }
    }
    var prev_sep = false;
    var i = start;
    while i < raw.len {
        let ch = if raw[i] == '\\' { '/' } else { raw[i] };
        if ch == '/' {
            if !prev_sep {
                out.push('/');
                prev_sep = true;
            }
        } else {
            out.push(ch);
            prev_sep = false;
        }
        i++;
    }
    while out.len > 1 && out[out.len - 1] == '/' {
        out.pop();
    }
}

fn rp_paths_equal_norm(a: const u8[:], b: const u8[:]) -> bool {
    var na: u8[>..] = [];
    var nb: u8[>..] = [];
    rp_normalize_rel_path(a, na);
    rp_normalize_rel_path(b, nb);
    return na == nb;
}

fn is_explicit_pack_path(candidate: const u8[:], entries: const config::ResourcePackConfig[:]) -> bool {
    for entry in entries {
        if rp_paths_equal_norm(entry.path, candidate) { return true; }
    }
    return false;
}

fn discover_local_packs_for_editions(
    reg:           Registry&,
    settings:      config::ResourcePacksConfig,
    java_base_url: const u8[:],
    excluded_path: const u8[:],
    java_on:       bool,
    bedrock_on:    bool,
) {
    if !settings.auto_discover || (!java_on && !bedrock_on) { return; }
    var listing: u8[>..] = [];
    if !list_dir(settings.directory, listing) { return; }
    var base_dir = settings.directory[..];
    while base_dir.len > 0 && (base_dir[base_dir.len - 1] == '/' || base_dir[base_dir.len - 1] == '\\') {
        base_dir = base_dir[..base_dir.len - 1];
    }
    var start: i64 = 0;
    while start < listing.len {
        var end = start;
        while end < listing.len && listing[end] != '\n' { end++; }
        var trim_end = end;
        if trim_end > start && listing[trim_end - 1] == '\r' { trim_end--; }
        let name = listing[start..trim_end];
        start = if end < listing.len { end + 1 } else { listing.len };
        if name.len == 0 || name == COOLDOWN_PACK_NAME || has_path_sep_or_nul(name) || name == "." || name == ".." { continue; }
        var path: u8[>..] = [];
        if base_dir.len > 0 {
            format(path, base_dir, "/", name);
        } else {
            path.append(name);
        }
        if path.len > 128
            || (excluded_path.len > 0 && rp_paths_equal_norm(path, excluded_path))
            || is_explicit_pack_path(path, settings.entries) {
            continue;
        }
        if is_dir(path) {
            if detect_dir(path) == PackEdition.Unknown { continue; }
        } else if !ends_with_ci(path, ".zip") && !ends_with_ci(path, ".mcpack") {
            continue;
        }
        var entry = config::ResourcePackConfig {};
        config::copy_limited128(entry.path, path);
        prepare_local_pack_for_editions(reg, entry, java_base_url, java_on, bedrock_on);
    }
}

fn discover_local_packs(
    reg: Registry&, settings: config::ResourcePacksConfig, java_base_url: const u8[:], excluded_path: const u8[:],
) {
    discover_local_packs_for_editions(reg, settings, java_base_url, excluded_path, true, true);
}
