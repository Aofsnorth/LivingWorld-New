// ZIP indexing and edition conversion for server resource packs.
namespace resourcepack;

import std;
import os;
import binary;
import core.net;
import core.auth;
import protocol.resourcepack;

struct PackZipMember {
    name_start:   i64,
    name_end:     i64,
    data_offset:  i64,
    packed_size:  i64,
    content_size: i64,
    crc:          u32,
    method:       u16,
}

const MAX_PACK_ZIP_MEMBERS: u16 = 8192;

// Index the central directory without extracting filenames onto the filesystem.
fn index_pack_zip(data: const u8[:], members: PackZipMember[>..]&) -> bool {
    members.clear();
    if data.len < 22 || data.len > MAX_PACK_ARCHIVE_BYTES { return false; }
    let min_end = max(0, data.len - 65557);
    var end = data.len - 22;
    while end >= min_end {
        let magic, _ = binary::read_u32le(data, end);
        let comment_len, _ = binary::read_u16le(data, end + 20);
        if magic == 0x06054B50 && end + 22 + comment_len == data.len { break; }
        end--;
    }
    if end < min_end { return false; }

    let disk, _ = binary::read_u32le(data, end + 4);
    let disk_count, _ = binary::read_u16le(data, end + 8);
    let count, _ = binary::read_u16le(data, end + 10);
    let size, _ = binary::read_u32le(data, end + 12);
    let offset, _ = binary::read_u32le(data, end + 16);
    let central_end: i64 = (offset as i64) + size;
    if disk != 0 || disk_count != count || count == 0 || count > MAX_PACK_ZIP_MEMBERS || central_end != end { return false; }

    var range_starts:  i64[>..] = [];
    var range_ends:    i64[>..] = [];
    var max_local_end: i64      = 0;
    var pos:           i64      = offset;
    for _ in count {
        if pos + 46 > central_end {
            members.clear();
            return false;
        }
        let magic, _ = binary::read_u32le(data, pos);
        if magic != 0x02014B50 {
            members.clear();
            return false;
        }
        let flags, _ = binary::read_u16le(data, pos + 8);
        let method, _ = binary::read_u16le(data, pos + 10);
        let crc, _ = binary::read_u32le(data, pos + 16);
        let packed, _ = binary::read_u32le(data, pos + 20);
        let unpacked, _ = binary::read_u32le(data, pos + 24);
        let name_len, _ = binary::read_u16le(data, pos + 28);
        let extra_len, _ = binary::read_u16le(data, pos + 30);
        let comment_len, _ = binary::read_u16le(data, pos + 32);
        let file_disk, _ = binary::read_u16le(data, pos + 34);
        let local_offset, _ = binary::read_u32le(data, pos + 42);
        let name_start = pos + 46;
        let name_end = name_start + name_len;
        pos = name_end + extra_len + comment_len;
        if pos > central_end || name_len == 0 || file_disk != 0 || (flags & 1) != 0 {
            members.clear();
            return false;
        }

        let local: i64 = local_offset;
        if local + 30 > offset {
            members.clear();
            return false;
        }
        let local_magic, _ = binary::read_u32le(data, local);
        let local_name_len, _ = binary::read_u16le(data, local + 26);
        let local_extra_len, _ = binary::read_u16le(data, local + 28);
        let data_start = local + 30 + local_name_len + local_extra_len;
        let data_end = data_start + packed;
        if local_magic != 0x04034B50 || data_end > offset || local_name_len != name_len {
            members.clear();
            return false;
        }
        let name = data[name_start..name_end];
        if data[local + 30..local + 30 + local_name_len] != name || !safe_pack_member_name(name) {
            members.clear();
            return false;
        }
        if local < max_local_end {
            for r in range_starts.len {
                if local < range_ends[r] && data_end > range_starts[r] {
                    members.clear();
                    return false;
                }
            }
        } else {
            max_local_end = data_end;
        }
        range_starts.push(local);
        range_ends.push(data_end);
        if name[name.len - 1] == '/' { continue; }
        for m in members {
            if m.name_end - m.name_start == name.len && data[m.name_start..m.name_end] == name {
                members.clear();
                return false;
            }
        }
        members.push(PackZipMember {
            name_start:  name_start, name_end: name_end, data_offset: data_start,
            packed_size: packed, content_size: unpacked, crc: crc, method: method,
        });
    }
    if pos != central_end {
        members.clear();
        return false;
    }
    return true;
}

fn safe_pack_member_name(name: const u8[:]) -> bool {
    var segment = 0;
    for i in name.len {
        let b = name[i];
        if b == 0 || b == '\\' || b == ':' { return false; }
        if b == '/' {
            if segment == i || name[segment..i] == "." || name[segment..i] == ".." { return false; }
            segment = i + 1;
        }
    }
    return name[segment..] != "." && name[segment..] != "..";
}

fn unpack_pack_member(data: const u8[:], member: PackZipMember, max_bytes: i64, out: u8[>..]&) -> bool {
    out.clear();
    if max_bytes < 0 || member.content_size < 0 || member.content_size > max_bytes { return false; }
    if member.data_offset < 0 || member.packed_size < 0 || member.data_offset > data.len || member.packed_size > data.len - member.data_offset {
        return false;
    }
    let packed = data[member.data_offset..member.data_offset + member.packed_size];
    if member.method == 0 {
        if member.packed_size != member.content_size { return false; }
        out.append(packed);
    } else if member.method == 8 {
        if !net::flate_decompress_limit(packed, max_bytes, out) { return false; }
    } else {
        return false;
    }
    return out.len == member.content_size && net::crc32(out) == member.crc;
}

fn pack_member_index(data: const u8[:], members: const PackZipMember[:], name: const u8[:]) -> i64 {
    for i in members.len {
        if data[members[i].name_start..members[i].name_end] == name { return i; }
    }
    return -1;
}

fn pack_archive_edition(data: const u8[:], members: const PackZipMember[:]) -> PackEdition {
    let java = pack_member_index(data, members, "pack.mcmeta") >= 0;
    let bedrock = pack_member_index(data, members, "manifest.json") >= 0;
    if java == bedrock { return PackEdition.Unknown; }
    return if java { PackEdition.Java } else { PackEdition.Bedrock };
}

// A stable UUID changes with content and distinguishes a converted pack from its source.
fn content_pack_uuid(archive: const u8[:], discriminator: u8, out: u8[>..]&) {
    var digest: u8[>..] = [];
    auth::sha256_raw(archive, digest);
    digest[6] = (digest[6] & 0x0F) | 0x40;
    digest[8] = (digest[8] & 0x3F) | 0x80;
    digest[15] = digest[15] ^ discriminator;
    let _ = auth::format_uuid_dashed(digest[..16], out);
}

// Opposite-edition output includes mapped textures and an edition-native manifest.
fn convert_pack_zip(
    data: const u8[:], members: const PackZipMember[:], edition: PackEdition, out: u8[>..]&,
) -> ConvertReport {
    out.clear();
    var report = ConvertReport {
        source: edition,
        target: if edition == PackEdition.Java { PackEdition.Bedrock } else { PackEdition.Java },
    };
    var entries: ZipEntryMeta[>..] = [];
    var bytes:   u8[>..]           = [];
    var path:    u8[>..]           = [];
    var textures = 0;
    for member in members {
        let name = data[member.name_start..member.name_end];
        if name == "pack.mcmeta" || name == "manifest.json" { continue; }
        path.clear();
        if !map_path(name, edition, path) {
            report.skipped++;
            continue;
        }
        if !unpack_pack_member(data, member, net::MAX_DECOMPRESS_BYTES, bytes) {
            out.clear();
            return report;
        }
        if !write_zip_member(out, entries, path, bytes) {
            out.clear();
            return report;
        }
        if path != "pack.png" && path != "pack_icon.png" { textures++; }
        report.copied++;
    }
    if textures == 0 {
        out.clear();
        return report;
    }
    bytes.clear();
    if report.target == PackEdition.Bedrock {
        var uuid:   u8[>..] = [];
        var module: u8[>..] = [];
        content_pack_uuid(data, 1, uuid);
        content_pack_uuid(data, 2, module);
        build_bedrock_manifest_json("LivingWorld Converted Pack", "Converted from Java Edition", uuid, module, bytes);
        if !write_zip_member(out, entries, "manifest.json", bytes) {
            out.clear();
            return report;
        }
    } else {
        build_java_pack_mcmeta("Converted from Bedrock Edition", 97, bytes);
        if !write_zip_member(out, entries, "pack.mcmeta", bytes) {
            out.clear();
            return report;
        }
    }
    report.ok = finish_zip(out, entries);
    if !report.ok { out.clear(); }
    return report;
}
