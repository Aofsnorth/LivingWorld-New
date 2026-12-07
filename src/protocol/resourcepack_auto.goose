// Discover local packs once at startup and register edition-specific downloads.
namespace resourcepack;

import std;
import os;
import core.auth;
import core.config;
import core.logging;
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
    format(url, base_url, "/resourcepacks/", uuid, ".zip");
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

fn prepare_local_pack(reg: Registry&, entry: config::ResourcePackConfig, java_base_url: const u8[:]) {
    if entry.editions == config::PackAudience.Disabled || entry.path == COOLDOWN_PACK_PATH { return; }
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

    var manifest_buf: u8[>..] = [];
    var pack_uuid:    u8[>..] = [];
    var is_boss_cooldown_pack = false;
    if extract_zip_manifest(original, manifest_buf) && extract_manifest_uuid(manifest_buf, pack_uuid) {
        let p_ub, p_ok = parse_uuid_bytes(pack_uuid);
        let b_ub, b_ok = parse_uuid_bytes(BOSS_COOLDOWN_PACK_UUID);
        is_boss_cooldown_pack = p_ok && b_ok && uuid_bytes_eq(p_ub, b_ub);
    }

    if entry.editions != config::PackAudience.Bedrock && !is_boss_cooldown_pack {
        if source == PackEdition.Java {
            log_pack_result(entry.path, source, register_hosted_java_zip(reg, original, java_base_url, entry.required));
        } else {
            var converted: u8[>..] = [];
            let report = convert_pack_zip(original, members, source, converted);
            let ok = report.ok && register_hosted_java_zip(reg, converted, java_base_url, entry.required);
            log_pack_result(entry.path, PackEdition.Java, ok, report.skipped);
        }
    }
    if entry.editions != config::PackAudience.Java {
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
            let report = convert_pack_zip(original, members, source, converted);
            let ok = report.ok && register_native_bedrock_zip(reg, converted, "", entry.required, bedrock_base);
            log_pack_result(entry.path, PackEdition.Bedrock, ok, report.skipped);
        }
    }
}

fn is_explicit_pack_path(candidate: const u8[:], entries: const config::ResourcePackConfig[:]) -> bool {
    for entry in entries {
        if entry.path == candidate { return true; }
    }
    return false;
}

fn discover_local_packs(
    reg: Registry&, settings: config::ResourcePacksConfig, java_base_url: const u8[:], excluded_path: const u8[:],
) {
    if !settings.auto_discover { return; }
    var listing: u8[>..] = [];
    if !list_dir(settings.directory, listing) { return; }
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
        format(path, settings.directory, "/", name);
        if path.len > 128 || path == excluded_path || is_explicit_pack_path(path, settings.entries) { continue; }
        if is_dir(path) {
            if detect_dir(path) == PackEdition.Unknown { continue; }
        } else if !ends_with_ci(path, ".zip") && !ends_with_ci(path, ".mcpack") {
            continue;
        }
        var entry = config::ResourcePackConfig {};
        config::copy_limited128(entry.path, path);
        prepare_local_pack(reg, entry, java_base_url);
    }
}
