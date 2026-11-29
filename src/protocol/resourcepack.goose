// Resource pack manifest, SHA-256 content registry, and Java <-> Bedrock
// directory/texture/manifest converter (`pack.mcmeta` <-> `manifest.json`).
namespace resourcepack;

import std;
import os;
import binary;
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

const PACK_CHUNK_SIZE: u32 = 131072; // 128 KiB standard Bedrock pack transfer chunk size

struct PackEntry {
    uuid:        u8[..40],
    version:     u8[..16],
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

fn register_pack(
    reg:       Registry&,
    uuid:      const u8[:],
    version:   const u8[:],
    url:       const u8[:],
    prompt:    const u8[:],
    data:      const u8[:],
    mandatory: bool,
) {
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

fn register_bytes(reg: Registry&, uuid: const u8[:], version: const u8[:], data: const u8[:], mandatory: bool) {
    register_pack(reg, uuid, version, "", "", data, mandatory);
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
fn find_by_pack_id(reg: Registry&, pack_id: const u8[:]) -> i64 {
    var split_at: i64 = -1;
    for i in pack_id.len {
        if pack_id[i] == '_' {
            split_at = i;
            break;
        }
    }
    let want_uuid = if split_at >= 0 { pack_id[..split_at] } else { pack_id };
    for i in reg.packs.len {
        if reg.packs[i].uuid == want_uuid { return i; }
    }
    let ub, ok_u = parse_uuid_bytes(want_uuid);
    if ok_u {
        return find_by_uuid_bytes(reg, ub);
    }
    return -1;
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
        "\",\n    \"version\": [1, 0, 0],\n    \"min_engine_version\": [1, 26, 0]\n  },\n  \"modules\": [\n    {\n      \"type\": \"resources\",\n      \"uuid\": \"",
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
                    let local_off = out.len as u32;
                    let crc = zip_crc32(fdata);
                    let fsize = fdata.len as u32;
                    let nlen = rel_path.len as u16;

                    // Local File Header (PK\x03\x04)
                    binary::write_u32le(out, 0x04034B50);
                    binary::write_u16le(out, 20);    // version needed to extract (2.0)
                    binary::write_u16le(out, 0);     // general purpose bit flag
                    binary::write_u16le(out, 0);     // compression method = 0 (STORED)
                    binary::write_u16le(out, 0);     // mod time
                    binary::write_u16le(out, 0);     // mod date
                    binary::write_u32le(out, crc);
                    binary::write_u32le(out, fsize); // compressed size
                    binary::write_u32le(out, fsize); // uncompressed size
                    binary::write_u16le(out, nlen);
                    binary::write_u16le(out, 0);     // extra field length
                    out.append(rel_path);
                    out.append(fdata);

                    var meta = ZipEntryMeta { crc: crc, size: fsize, local_of: local_off };
                    let cap = if rel_path.len < 256 { rel_path.len } else { 256 };
                    for k in cap { meta.name.push(rel_path[k]); }
                    entries.push(meta);
                }
            }
        }
    }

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
fn load_bedrock_pack_dir(reg: Registry&, dir_path: const u8[:], mandatory: bool) -> bool {
    var mpath: u8[>..] = [];
    format(mpath, dir_path, "/manifest.json");
    if !file_exists(mpath) { return false; }
    var mjson: u8[>..] = [];
    if !read_file(mpath, mjson) || mjson.len == 0 { return false; }
    var uuid: u8[>..] = [];
    if !extract_manifest_uuid(mjson, uuid) { return false; }
    let _, valid_uuid = parse_uuid_bytes(uuid);
    if !valid_uuid { return false; }
    if find_by_uuid(reg, uuid) >= 0 { return true; }
    var ver: u8[>..] = [];
    if !extract_manifest_version(mjson, ver) {
        ver.append("1.0.0");
    }
    var zip_bytes: u8[>..] = [];
    if !pack_dir_to_zip(dir_path, zip_bytes) || zip_bytes.len == 0 { return false; }
    register_bytes(reg, uuid, ver, zip_bytes, mandatory);
    return true;
}
