// Unified Java + Bedrock Resource Pack System.
//
// How both editions serve resource packs:
// - Java Edition (26.3, Protocol 777): During the Configuration phase, any registered
//   `PackEntry` with a non-empty validated HTTP/HTTPS `url` is pushed to the client via
//   `CB_CFG_RESOURCE_PACK_PUSH` (0x09) with UUID, URL, 40-char hex SHA-1 hash (or empty
//   for unverified), `mandatory` flag, and optional prompt text. The client replies via
//   `SB_CFG_RESOURCE_PACK` (0x06), disconnecting if a mandatory pack is declined or fails.
// - Bedrock Edition (26.66, Protocol 2225 Cereal): During the login handshake, registered
//   packs are advertised in `ResourcePacksInfo` (0x06) and ordered in `ResourcePackStack`
//   (0x07). When a client requests downloads, the server sends `ResourcePackDataInfo`
//   (0x52, SHA-256 + total size + 128 KiB chunk count) and streams chunks via
//   `ResourcePackChunkRequest` (0x54) / `ResourcePackChunkData` (0x53). Bedrock packs can
//   be loaded from unpacked directories (auto-packaged via pure-Goose STORED ZIP
//   `pack_dir_to_zip`) or directly from `.zip` / `.mcpack` archives.
//
// Also includes a Java <-> Bedrock directory/texture/manifest converter
// (`pack.mcmeta` <-> `manifest.json`).
namespace resourcepack;

import std;
import os;
import binary;
import core.logging;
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

const PACK_CHUNK_SIZE: u32 = 131072; // 128 KiB standard Bedrock pack transfer chunk size
// All historical LivingWorld cooldown packs share this identity. The
// renderer is quarantined until an independent native HUD transport exists.
const COOLDOWN_PACK_UUID = "7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47";
const COOLDOWN_MODULE_UUID = "3e9a1c5d-64b8-4f20-9a7e-8c1d4b6f2a93";
const BOSS_COOLDOWN_PACK_UUID = "8f3c5a1b-4d2e-49a7-9c12-6e8b3f4a0d51";

struct PackEntry {
    uuid:        u8[..40],
    version:     u8[..16],
    subpack:     u8[..64]  = "",
    java_only:   bool      = false,
    url:         u8[..256] = "",
    prompt:      u8[..128] = "",
    size:        i64,
    sha256:      u8[..64],
    sha256_raw:  u8[32] = [0; 32],
    uuid_bytes:  u8[16] = [0; 16],
    data_offset: i64    = 0,
    data_len:    i64    = 0,
    mandatory:   bool   = false,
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
            if bi >= 16 { return out, false; }
            out[bi] = ((hi << 4) | n) as u8;
            bi++;
            hi = -1;
        }
    }
    return out, bi == 16 && hi < 0;
}

fn hex_to_raw32(hex64: const u8[:]) -> u8[32] {
    var out: u8[32] = [0; 32];
    if hex64.len < 64 { return out; }
    for i in 32 {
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

fn manifest_has_quarantined_uuid(mjson: const u8[:]) -> bool {
    let needles: const u8[:][2] = [COOLDOWN_PACK_UUID, COOLDOWN_MODULE_UUID];
    for needle in needles {
        if mjson.len < needle.len { continue; }
        for i in mjson.len - needle.len + 1 {
            var ok = true;
            for j in needle.len {
                var a = mjson[i + j];
                var b = needle[j];
                if a >= 'A' && a <= 'Z' { a += 32; }
                if b >= 'A' && b <= 'Z' { b += 32; }
                if a != b { ok = false; break; }
            }
            if ok { return true; }
        }
    }
    return false;
}

fn is_reserved_cooldown_uuid(uuid: const u8[:]) -> bool {
    let actual, valid = parse_uuid_bytes(uuid);
    if !valid { return false; }
    let exp_hdr, _ = parse_uuid_bytes(COOLDOWN_PACK_UUID);
    var match_hdr = true;
    for i in 16 {
        if actual[i] != exp_hdr[i] { match_hdr = false; break; }
    }
    if match_hdr { return true; }
    let exp_mod, _ = parse_uuid_bytes(COOLDOWN_MODULE_UUID);
    for i in 16 {
        if actual[i] != exp_mod[i] { return false; }
    }
    return true;
}

fn has_boss_cooldown_pack(reg: Registry&) -> bool {
    let expected, ok = parse_uuid_bytes(BOSS_COOLDOWN_PACK_UUID);
    if !ok { return false; }
    let idx = find_by_uuid_bytes(reg, expected);
    return idx >= 0 && !reg.packs[idx].java_only;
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
    if is_reserved_cooldown_uuid(uuid) { return; }
    let off = reg.blob.len;
    reg.blob.append(data);
    var e = PackEntry {
        uuid:        "",
        version:     "",
        url:         "",
        prompt:      "",
        size:        data.len,
        sha256:      "",
        data_offset: off,
        data_len:    data.len,
        mandatory:   mandatory,
    };
    let nu = if uuid.len < 40 { uuid.len } else { 40 };
    for i in nu { e.uuid.push(uuid[i]); }
    let nv = if version.len < 16 { version.len } else { 16 };
    for i in nv { e.version.push(version[i]); }
    let nurl = if url.len < 256 { url.len } else { 256 };
    for i in nurl { e.url.push(url[i]); }
    let npr = if prompt.len < 128 { prompt.len } else { 128 };
    for i in npr { e.prompt.push(prompt[i]); }
    for i in min(subpack.len, 64) { e.subpack.push(subpack[i]); }
    let ub, ub_ok = parse_uuid_bytes(uuid);
    if ub_ok { e.uuid_bytes = ub; }
    var h: u8[>..] = [];
    net::sha256_hex(data, h);
    for i in h.len {
        if i < 64 { e.sha256.push(h[i]); }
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
    if url.len == 0 || url.len > 256 { return false; }
    var host_start: i64 = 0;
    if url.len > 8 && url[..8] == "https://" {
        host_start = 8;
    } else if url.len > 7 && url[..7] == "http://" {
        host_start = 7;
    } else {
        return false;
    }
    if host_start >= url.len || url[host_start] == '/' { return false; }
    for i in url.len {
        let c = url[i];
        if c <= ' ' || c >= 127 { return false; }
    }
    return true;
}

// Validates a 40-character hexadecimal SHA-1 digest (Java Edition resource pack hash).
fn is_valid_sha1_hex(hash: const u8[:]) -> bool {
    if hash.len != 40 { return false; }
    for i in hash.len {
        if hex_nibble(hash[i]) < 0 { return false; }
    }
    return true;
}

// Validates a 64-character hexadecimal SHA-256 digest (Bedrock pack integrity hash).
fn is_valid_sha256_hex(hash: const u8[:]) -> bool {
    if hash.len != 64 { return false; }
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
    if find_by_uuid(reg, uuid) >= 0 { return true; }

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
    let nu = min(uuid.len, 40);
    for i in nu { e.uuid.push(uuid[i]); }
    let nv = min(version.len, 16);
    for i in nv { e.version.push(version[i]); }
    let nurl = min(url.len, 256);
    for i in nurl { e.url.push(url[i]); }
    let npr = min(prompt.len, 128);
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
        var eq = true;
        for k in 16 {
            if reg.packs[i].uuid_bytes[k] != uuid_bytes[k] {
                eq = false;
                break;
            }
        }
        if eq { return i; }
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
            return -1;
        }
    }
    let ub, ok_u = parse_uuid_bytes(want_uuid);
    if ok_u {
        let found = find_by_uuid_bytes(reg, ub);
        if found >= 0 && !reg.packs[found].java_only {
            if split_at < 0 || pack_id[split_at + 1..] == reg.packs[found].version { return found; }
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
    let cs = if chunk_sz == 0 { PACK_CHUNK_SIZE as i64 } else { chunk_sz as i64 };
    return ((size + cs - 1) / cs) as u32;
}

fn slice_chunk(reg: Registry&, idx: i64, chunk_index: u32, chunk_sz: u32, out: u8[>..]&) -> u64, bool {
    if idx < 0 || idx >= reg.packs.len { return 0, false; }
    let e = reg.packs[idx];
    let cs = if chunk_sz == 0 { PACK_CHUNK_SIZE as i64 } else { chunk_sz as i64 };
    let rel_off = chunk_index * cs;
    if rel_off < 0 || rel_off >= e.data_len { return 0, false; }
    let rem = e.data_len - rel_off;
    let take = if rem < cs { rem } else { cs };
    let abs_start = e.data_offset + rel_off;
    if abs_start + take > reg.blob.len { return 0, false; }
    out.append(reg.blob[abs_start..(abs_start + take)]);
    return rel_off as u64, true;
}

// Generates a valid Java Edition 26.3 `pack.mcmeta` JSON string (resource pack format 97.1).
fn build_java_pack_mcmeta(description: const u8[:], pack_format: i32, out: u8[>..]&) {
    let pf = if pack_format > 0 { pack_format } else { 97 };
    format(out, "{\n  \"pack\": {\n    \"pack_format\": ", pf, ",\n    \"min_format\": [", pf, ", 1],\n    \"max_format\": [", pf, ", 1],\n    \"description\": \"", description, "\"\n  }\n}\n");
}

// Generates a valid Bedrock Edition 26.66 `manifest.json` string (format_version 2).
fn build_bedrock_manifest_json(
    name:        const u8[:],
    description: const u8[:],
    header_uuid: const u8[:],
    module_uuid: const u8[:],
    out:         u8[>..]&,
) {
    format(out,
        "{\n  \"format_version\": 2,\n  \"header\": {\n    \"name\": \"", name,
        "\",\n    \"description\": \"", description,
        "\",\n    \"uuid\": \"", header_uuid,
        "\",\n    \"version\": [1, 0, 0],\n    \"min_engine_version\": [1, 26, 66]\n  },\n  \"modules\": [\n    {\n      \"type\": \"resources\",\n      \"uuid\": \"",
        module_uuid,
        "\",\n      \"version\": [1, 0, 0]\n    }\n  ]\n}\n",
    );
}

// Maps a Java resource pack texture path (e.g. `assets/minecraft/textures/block/stone.png`)
// to its Bedrock equivalent (`textures/blocks/stone.png`).
fn map_java_to_bedrock_texture(java_path: const u8[:], out: u8[>..]&) -> bool {
    let p_block = "assets/minecraft/textures/block/";
    if java_path.len > p_block.len && java_path[..p_block.len] == p_block {
        out.append("textures/blocks/");
        out.append(java_path[p_block.len..]);
        return true;
    }
    let p_item = "assets/minecraft/textures/item/";
    if java_path.len > p_item.len && java_path[..p_item.len] == p_item {
        out.append("textures/items/");
        out.append(java_path[p_item.len..]);
        return true;
    }
    let p_ent = "assets/minecraft/textures/entity/";
    if java_path.len > p_ent.len && java_path[..p_ent.len] == p_ent {
        out.append("textures/entity/");
        out.append(java_path[p_ent.len..]);
        return true;
    }
    return false;
}

// Maps a Bedrock resource pack texture path (`textures/blocks/stone.png`) to Java format.
fn map_bedrock_to_java_texture(bedrock_path: const u8[:], out: u8[>..]&) -> bool {
    let p_blocks = "textures/blocks/";
    if bedrock_path.len > p_blocks.len && bedrock_path[..p_blocks.len] == p_blocks {
        out.append("assets/minecraft/textures/block/");
        out.append(bedrock_path[p_blocks.len..]);
        return true;
    }
    let p_items = "textures/items/";
    if bedrock_path.len > p_items.len && bedrock_path[..p_items.len] == p_items {
        out.append("assets/minecraft/textures/item/");
        out.append(bedrock_path[p_items.len..]);
        return true;
    }
    return false;
}

fn ends_with_png(s: const u8[:]) -> bool {
    if s.len < 4 { return false; }
    let a = s[s.len - 4];
    let b = s[s.len - 3];
    let c = s[s.len - 2];
    let d = s[s.len - 1];
    return a == '.' && (b == 'p' || b == 'P') && (c == 'n' || c == 'N') && (d == 'g' || d == 'G');
}

fn find_slash(s: const u8[:], start: i64) -> i64 {
    for i in start..s.len {
        if s[i] == '/' { return i; }
    }
    return -1;
}

// Maps any relative path inside a Java or Bedrock pack directory to the opposite edition.
fn map_path(rel: const u8[:], from: PackEdition, out: u8[>..]&) -> bool {
    if from == PackEdition.Java {
        if rel == "pack.png" {
            out.append("pack_icon.png");
            return true;
        }
        if !ends_with_png(rel) { return false; }
        // assets/<ns>/textures/<sub>/<rest>
        let p0 = "assets/";
        if rel.len <= p0.len || rel[..p0.len] != p0 { return false; }
        let s1 = find_slash(rel, p0.len);
        if s1 < 0 { return false; }
        let tex = "/textures/";
        if s1 + tex.len >= rel.len || rel[s1..(s1 + tex.len)] != tex { return false; }
        let sub_start = s1 + tex.len;
        let s2 = find_slash(rel, sub_start);
        if s2 < 0 || s2 + 1 >= rel.len { return false; }
        let sub = rel[sub_start..s2];
        let rest = rel[(s2 + 1)..];
        out.append("textures/");
        if sub == "block" {
            out.append("blocks");
        } else if sub == "item" {
            out.append("items");
        } else {
            out.append(sub);
        }
        out.append("/");
        out.append(rest);
        return true;
    }
    if from == PackEdition.Bedrock {
        if rel == "pack_icon.png" {
            out.append("pack.png");
            return true;
        }
        if !ends_with_png(rel) { return false; }
        // textures/<sub>/<rest>
        let p0 = "textures/";
        if rel.len <= p0.len || rel[..p0.len] != p0 { return false; }
        let s1 = find_slash(rel, p0.len);
        if s1 < 0 || s1 + 1 >= rel.len { return false; }
        let sub = rel[p0.len..s1];
        let rest = rel[(s1 + 1)..];
        out.append("assets/minecraft/textures/");
        if sub == "blocks" {
            out.append("block");
        } else if sub == "items" {
            out.append("item");
        } else {
            out.append(sub);
        }
        out.append("/");
        out.append(rest);
        return true;
    }
    return false;
}

fn make_dir_all(path: const u8[:]) {
    if path.len == 0 { return; }
    for i in 1..path.len {
        if path[i] == '/' || path[i] == '\\' {
            if i == 2 && path[1] == ':' { continue; }
            let _ = make_dir(path[..i]);
        }
    }
    let _ = make_dir(path);
}

fn make_parent_dir(file_path: const u8[:]) {
    var last: i64 = -1;
    for i in file_path.len {
        if file_path[i] == '/' || file_path[i] == '\\' { last = i; }
    }
    if last > 0 {
        make_dir_all(file_path[..last]);
    }
}

fn detect_dir(src_dir: const u8[:]) -> PackEdition {
    var p_java: u8[>..] = [];
    format(p_java, src_dir, "/pack.mcmeta");
    if file_exists(p_java) { return PackEdition.Java; }
    var p_bed: u8[>..] = [];
    format(p_bed, src_dir, "/manifest.json");
    if file_exists(p_bed) { return PackEdition.Bedrock; }
    return PackEdition.Unknown;
}

fn walk_convert(
    src_root: const u8[:],
    dst_root: const u8[:],
    from:     PackEdition,
    rep:      ConvertReport&,
) {
    // Iterative directory traversal (no recursion, bounded stack usage).
    var queue: u8[..256][>..] = [];
    queue.push("");
    var head: i64 = 0;

    while head < queue.len {
        let rel_dir: const u8[:] = queue[head];
        head += 1;

        var cur_dir: u8[>..] = [];
        if rel_dir.len == 0 {
            cur_dir.append(src_root);
        } else {
            format(cur_dir, src_root, "/", rel_dir);
        }
        var listing: u8[>..] = [];
        if !list_dir(cur_dir, listing) { continue; }

        var start: i64 = 0;
        for i in listing.len {
            if listing[i] == '\n' {
                let name = listing[start..i];
                start = i + 1;
                if name.len == 0 { continue; }
                var rel_path: u8[>..] = [];
                if rel_dir.len == 0 {
                    rel_path.append(name);
                } else {
                    format(rel_path, rel_dir, "/", name);
                }
                var full_src: u8[>..] = [];
                format(full_src, src_root, "/", rel_path);
                if is_dir(full_src) {
                    if rel_path.len <= 256 {
                        var sub: u8[..256] = "";
                        for k in rel_path.len { sub.push(rel_path[k]); }
                        queue.push(sub);
                    }
                } else {
                    var dst_rel: u8[>..] = [];
                    if map_path(rel_path, from, dst_rel) {
                        var full_dst: u8[>..] = [];
                        format(full_dst, dst_root, "/", dst_rel);
                        make_parent_dir(full_dst);
                        var data: u8[>..] = [];
                        if read_file(full_src, data) && write_file(full_dst, data) {
                            rep.copied += 1;
                        } else {
                            rep.skipped += 1;
                        }
                    } else {
                        rep.skipped += 1;
                    }
                }
            }
        }
    }
}

// Auto-detects Java vs Bedrock resource pack in `src_dir` and writes the converted
// opposite-edition pack (textures, icon, and manifest) into `dst_dir`.
fn convert_dir(src_dir: const u8[:], dst_dir: const u8[:]) -> ConvertReport {
    var rep = ConvertReport {};
    let ed = detect_dir(src_dir);
    if ed == PackEdition.Unknown { return rep; }
    rep.source = ed;
    rep.target = if ed == PackEdition.Java { PackEdition.Bedrock } else { PackEdition.Java };
    make_dir_all(dst_dir);
    walk_convert(src_dir, dst_dir, ed, rep);

    var manifest: u8[>..] = [];
    var mpath:    u8[>..] = [];
    if rep.target == PackEdition.Bedrock {
        build_bedrock_manifest_json(
            "LivingWorld Converted Pack",
            "Converted from a Java pack by LivingWorld",
            "11111111-2222-3333-4444-555555555555",
            "66666666-7777-8888-9999-aaaaaaaaaaaa",
            manifest,
        );
        format(mpath, dst_dir, "/manifest.json");
    } else {
        build_java_pack_mcmeta("Converted from a Bedrock pack by LivingWorld", 97, manifest);
        format(mpath, dst_dir, "/pack.mcmeta");
    }
    rep.ok = write_file(mpath, manifest);
    return rep;
}

// IEEE 802.3 CRC-32 for uncompressed (STORED) ZIP resource pack archives.
fn zip_crc32(data: const u8[:]) -> u32 {
    var crc: u32 = 0xFFFFFFFF;
    let poly: u32 = 0xEDB88320;
    for i in data.len {
        crc = crc ^ data[i];
        for _ in 8 {
            if (crc & 1) != 0 {
                crc = (crc >> 1) ^ poly;
            } else {
                crc = crc >> 1;
            }
        }
    }
    return crc ^ 0xFFFFFFFF;
}

struct ZipEntryMeta {
    name:     u8[..256] = "",
    crc:      u32       = 0,
    size:     u32       = 0,
    local_of: u32       = 0,
}

// Packs all files inside `dir_path` into a valid uncompressed (STORED) ZIP archive in `out`.
fn pack_dir_to_zip(dir_path: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if !is_dir(dir_path) { return false; }

    var queue: u8[..256][>..] = [];
    queue.push("");
    var head:    i64               = 0;
    var entries: ZipEntryMeta[>..] = [];

    while head < queue.len {
        let rel_dir: const u8[:] = queue[head];
        head += 1;

        var cur_dir: u8[>..] = [];
        if rel_dir.len == 0 {
            cur_dir.append(dir_path);
        } else {
            format(cur_dir, dir_path, "/", rel_dir);
        }
        var listing: u8[>..] = [];
        if !list_dir(cur_dir, listing) { continue; }

        var start: i64 = 0;
        for i in listing.len {
            if listing[i] == '\n' {
                let name = listing[start..i];
                start = i + 1;
                if name.len == 0 { continue; }
                var rel_path: u8[>..] = [];
                if rel_dir.len == 0 {
                    rel_path.append(name);
                } else {
                    format(rel_path, rel_dir, "/", name);
                }
                var full_path: u8[>..] = [];
                format(full_path, dir_path, "/", rel_path);
                if is_dir(full_path) {
                    if rel_path.len <= 256 {
                        var sub: u8[..256] = "";
                        for k in rel_path.len { sub.push(rel_path[k]); }
                        queue.push(sub);
                    }
                } else {
                    var fdata: u8[>..] = [];
                    if !read_file(full_path, fdata) { continue; }
                    if !write_zip_member(out, entries, rel_path, fdata) { return false; }
                }
            }
        }
    }

    return finish_zip(out, entries);
}

fn write_zip_member(out: u8[>..]&, entries: ZipEntryMeta[>..]&, path: const u8[:], data: const u8[:]) -> bool {
    if path.len == 0 || path.len > 256 || entries.len >= 65535 || out.len + data.len > MAX_PACK_ARCHIVE_BYTES {
        return false;
    }
    let offset = out.len as u32;
    let crc = net::crc32(data);
    let size = data.len as u32;
    binary::write_u32le(out, 0x04034B50);
    binary::write_u16le(out, 20); // ZIP 2.0
    for _ in 4 { binary::write_u16le(out, 0); } // flags, STORED, time, date
    binary::write_u32le(out, crc);
    binary::write_u32le(out, size);
    binary::write_u32le(out, size);
    binary::write_u16le(out, path.len as u16);
    binary::write_u16le(out, 0); // extra fields
    out.append(path);
    out.append(data);
    var meta = ZipEntryMeta { crc: crc, size: size, local_of: offset };
    for b in path { meta.name.push(b); }
    entries.push(meta);
    return true;
}

fn finish_zip(out: u8[>..]&, entries: const ZipEntryMeta[:]) -> bool {
    if entries.len == 0 { return false; }

    let cd_start = out.len as u32;
    for ei in entries.len {
        let e = entries[ei];
        // Central Directory File Header (PK\x01\x02)
        binary::write_u32le(out, 0x02014B50);
        binary::write_u16le(out, 20); // version made by
        binary::write_u16le(out, 20); // version needed
        binary::write_u16le(out, 0);  // flags
        binary::write_u16le(out, 0);  // method = STORED
        binary::write_u16le(out, 0);  // mod time
        binary::write_u16le(out, 0);  // mod date
        binary::write_u32le(out, e.crc);
        binary::write_u32le(out, e.size);
        binary::write_u32le(out, e.size);
        binary::write_u16le(out, e.name.len as u16);
        binary::write_u16le(out, 0);  // extra len
        binary::write_u16le(out, 0);  // comment len
        binary::write_u16le(out, 0);  // disk number start
        binary::write_u16le(out, 0);  // internal file attrs
        binary::write_u32le(out, 0);  // external file attrs
        binary::write_u32le(out, e.local_of);
        out.append(e.name);
    }
    let cd_size = (out.len as u32) - cd_start;

    // End of Central Directory Record (PK\x05\x06)
    binary::write_u32le(out, 0x06054B50);
    binary::write_u16le(out, 0);                   // disk number
    binary::write_u16le(out, 0);                   // disk with central dir
    binary::write_u16le(out, entries.len as u16);  // entries on this disk
    binary::write_u16le(out, entries.len as u16);  // total entries
    binary::write_u32le(out, cd_size);
    binary::write_u32le(out, cd_start);
    binary::write_u16le(out, 0);                   // comment len
    return true;
}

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
                if j > start && (j - start) <= 40 {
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
                            v = v * 10 + (json[j] - '0');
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

// Loads a Bedrock resource pack directory (containing `manifest.json`), packages it into an
// in-memory ZIP archive, and registers it in `reg` (with empty URL so only Bedrock serves it).
// Returns false safely when the directory or manifest is absent.
fn load_bedrock_pack_dir(reg: Registry&, dir_path: const u8[:], mandatory: bool, subpack: const u8[:] = "") -> bool {
    var mpath: u8[>..] = [];
    format(mpath, dir_path, "/manifest.json");
    if !file_exists(mpath) { return false; }
    var mjson: u8[>..] = [];
    if !read_file(mpath, mjson) || mjson.len == 0 { return false; }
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

fn is_manifest_entry_name(name: const u8[:]) -> bool {
    if name == "manifest.json" { return true; }
    let suffix = "/manifest.json";
    if name.len > suffix.len && name[(name.len - suffix.len)..] == suffix { return true; }
    return false;
}

// Extracts `manifest.json` from a Bedrock `.zip` or `.mcpack` archive (supporting both
// STORED method 0 and raw DEFLATE method 8 entries via the ZIP Central Directory).
fn extract_zip_manifest(zip_data: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if zip_data.len < 22 { return false; }
    let sig0, ok0 = binary::read_u32le(zip_data, 0);
    if !ok0 || sig0 != 0x04034B50 { return false; }

    let min_eocd = if zip_data.len > 65557 { zip_data.len - 65557 } else { 0 };
    var eocd_off: i64 = -1;
    var scan:     i64 = zip_data.len - 22;
    while scan >= min_eocd {
        let esig, eok = binary::read_u32le(zip_data, scan);
        if eok && esig == 0x06054B50 {
            eocd_off = scan;
            break;
        }
        scan--;
    }
    if eocd_off < 0 { return false; }

    let cd_entries_u, ok_ce = binary::read_u16le(zip_data, eocd_off + 10);
    let cd_size_u, ok_cs = binary::read_u32le(zip_data, eocd_off + 12);
    let cd_off_u, ok_co = binary::read_u32le(zip_data, eocd_off + 16);
    if !ok_ce || !ok_cs || !ok_co { return false; }
    let cd_off: i64 = cd_off_u;
    let cd_end: i64 = cd_off + cd_size_u;
    if cd_off < 0 || cd_end > zip_data.len { return false; }

    var pos: i64 = cd_off;
    for _ in cd_entries_u as i64 {
        if pos + 46 > cd_end { break; }
        let csig, ok_s = binary::read_u32le(zip_data, pos);
        if !ok_s || csig != 0x02014B50 { break; }
        let method, ok_m = binary::read_u16le(zip_data, pos + 10);
        let comp_sz_u, ok_cz = binary::read_u32le(zip_data, pos + 20);
        let nlen_u, ok_nl = binary::read_u16le(zip_data, pos + 28);
        let elen_u, ok_el = binary::read_u16le(zip_data, pos + 30);
        let clen_u, ok_cl = binary::read_u16le(zip_data, pos + 32);
        let l_off_u, ok_lo = binary::read_u32le(zip_data, pos + 42);
        if !ok_m || !ok_cz || !ok_nl || !ok_el || !ok_cl || !ok_lo { break; }
        let nlen:     i64 = nlen_u;
        let next_pos: i64 = pos + 46 + nlen + elen_u + clen_u;
        if next_pos > cd_end { break; }
        let entry_name = zip_data[(pos + 46)..(pos + 46 + nlen)];
        if is_manifest_entry_name(entry_name) {
            let l_off: i64 = l_off_u;
            if l_off < 0 || l_off + 30 > zip_data.len { return false; }
            let lsig, ok_ls = binary::read_u32le(zip_data, l_off);
            let l_nlen_u, ok_ln = binary::read_u16le(zip_data, l_off + 26);
            let l_elen_u, ok_le = binary::read_u16le(zip_data, l_off + 28);
            if !ok_ls || lsig != 0x04034B50 || !ok_ln || !ok_le { return false; }
            let d_start: i64 = l_off + 30 + l_nlen_u + l_elen_u;
            let d_end:   i64 = d_start + comp_sz_u;
            if d_start < 0 || d_end > zip_data.len { return false; }
            if method == 0 {
                out.append(zip_data[d_start..d_end]);
                return out.len > 0;
            }
            if method == 8 {
                return net::flate_decompress_limit(zip_data[d_start..d_end], 262144, out) && out.len > 0;
            }
            return false;
        }
        pos = next_pos;
    }
    return false;
}

// Loads a pre-packaged Bedrock `.zip` or `.mcpack` resource pack archive, extracts its
// UUID and version from `manifest.json`, and registers its raw ZIP bytes for chunked
// Bedrock serving. Returns false safely if missing or invalid.
fn load_bedrock_pack_zip(reg: Registry&, file_path: const u8[:], mandatory: bool, subpack: const u8[:] = "") -> bool {
    if !file_exists(file_path) { return false; }
    var zip_bytes: u8[>..] = [];
    if !read_file(file_path, zip_bytes) || zip_bytes.len < 22 { return false; }
    if zip_bytes.len > MAX_PACK_ARCHIVE_BYTES {
        var msg: u8[>..] = [];
        format(
            msg, "Rejecting oversized Bedrock pack archive ", file_path,
            " (", zip_bytes.len, " > ", MAX_PACK_ARCHIVE_BYTES, " bytes)",
        );
        logging::warn("resourcepack", msg);
        return false;
    }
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
    for i in listing.len {
        if listing[i] == '\n' {
            let name = listing[start..i];
            start = i + 1;
            if name.len == 0 { continue; }
            var full: u8[>..] = [];
            format(full, packs_dir, "/", name);
            if load_bedrock_pack(reg, full, mandatory) {
                loaded++;
            }
        }
    }
    return loaded;
}
