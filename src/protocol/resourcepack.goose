// Resource pack manifest, SHA-256 content registry, and Java <-> Bedrock
// directory/texture/manifest converter (`pack.mcmeta` <-> `manifest.json`).
namespace resourcepack;

import std;
import os;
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

struct PackEntry {
    uuid:      u8[..40],
    version:   u8[..16],
    size:      i64,
    sha256:    u8[..64],
    mandatory: bool = false,
}

root struct Registry {
    packs: PackEntry[>..] = [],
}

fn register_bytes(reg: Registry&, uuid: const u8[:], version: const u8[:], data: const u8[:], mandatory: bool) {
    var e = PackEntry { uuid: "", version: "", size: data.len, sha256: "", mandatory: mandatory };
    let nu = if uuid.len < 40 { uuid.len } else { 40 };
    for i in nu { e.uuid.push(uuid[i]); }
    let nv = if version.len < 16 { version.len } else { 16 };
    for i in nv { e.version.push(version[i]); }
    var h: u8[>..] = [];
    net::sha256_hex(data, h);
    for i in h.len {
        if i < 64 { e.sha256.push(h[i]); }
    }
    reg.packs.push(e);
}

fn find_by_uuid(reg: Registry&, uuid: const u8[:]) -> i64 {
    for i in reg.packs.len {
        if reg.packs[i].uuid == uuid { return i; }
    }
    return -1;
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
