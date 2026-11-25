// Resource pack manifest, SHA-256 content registry, and Java <-> Bedrock
// texture path & manifest converter (`pack.mcmeta` <-> `manifest.json`).
namespace resourcepack;

import std;
import core.net;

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

// Generates a valid Java Edition 26.3 `pack.mcmeta` JSON string.
fn build_java_pack_mcmeta(description: const u8[:], pack_format: i32, out: u8[>..]&) {
    let pf = if pack_format > 0 { pack_format } else { 55 };
    format(out, "{\n  \"pack\": {\n    \"pack_format\": ", pf, ",\n    \"description\": \"", description, "\"\n  }\n}\n");
}

// Generates a valid Bedrock Edition 1.26.50 `manifest.json` string (format_version 2).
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
