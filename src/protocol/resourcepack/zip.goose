// Pure-Goose STORED ZIP packer and Central Directory manifest extractor for resource packs.
namespace resourcepack;

import std;
import os;
import binary;
import core.net;
import protocol.resourcepack.registry;

const ZIP_LOCAL_HEADER_SIG:          u32 = 0x04034B50;
const ZIP_CENTRAL_DIR_SIG:           u32 = 0x02014B50;
const ZIP_EOCD_SIG:                  u32 = 0x06054B50;
const ZIP_VERSION_20:                u16 = 20;
const ZIP_METHOD_STORED:             u16 = 0;
const ZIP_METHOD_DEFLATE:            u16 = 8;
const ZIP_EOCD_MIN_LEN:              i64 = 22;
const ZIP_EOCD_MAX_SEARCH:           i64 = 65557;
const ZIP_LOCAL_HEADER_LEN:          i64 = 30;
const ZIP_CENTRAL_HEADER_LEN:        i64 = 46;
const ZIP_MAX_ENTRIES:               i64 = 65535;
const ZIP_PATH_CAP:                  i64 = 256;
const MAX_MANIFEST_DECOMPRESS_BYTES: i64 = 262144;

struct ZipEntryMeta {
    name:     u8[..ZIP_PATH_CAP] = "",
    crc:      u32                = 0,
    size:     u32                = 0,
    local_of: u32                = 0,
}

// Packs all files inside `dir_path` into a valid uncompressed (STORED) ZIP archive in `out`.
fn pack_dir_to_zip(dir_path: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if !is_dir(dir_path) { return false; }

    var queue: u8[..ZIP_PATH_CAP][>..] = [];
    queue.push("");
    var head:    i64               = 0;
    var entries: ZipEntryMeta[>..] = [];

    while head < queue.len {
        var rel_dir: u8[>..] = [];
        rel_dir.append(queue[head]);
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
        for i in listing.len + 1 {
            if i == listing.len || listing[i] == '\n' {
                if i == start {
                    start = i + 1;
                    continue;
                }
                let name = listing[start..i];
                start = i + 1;
                if name == "." || name == ".." { continue; }
                var rel_path: u8[>..] = [];
                if rel_dir.len == 0 {
                    rel_path.append(name);
                } else {
                    format(rel_path, rel_dir, "/", name);
                }
                var full_path: u8[>..] = [];
                format(full_path, dir_path, "/", rel_path);
                if is_dir(full_path) {
                    if rel_path.len <= ZIP_PATH_CAP {
                        var sub: u8[..ZIP_PATH_CAP] = "";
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
    if path.len == 0 || path.len > ZIP_PATH_CAP || entries.len >= ZIP_MAX_ENTRIES {
        return false;
    }
    let member_bytes = ZIP_LOCAL_HEADER_LEN + path.len + data.len;
    if member_bytes > MAX_PACK_ARCHIVE_BYTES || out.len > MAX_PACK_ARCHIVE_BYTES - member_bytes {
        return false;
    }
    let offset = out.len as u32;
    let crc = net::crc32(data);
    let size = data.len as u32;
    binary::write_u32le(out, ZIP_LOCAL_HEADER_SIG);
    binary::write_u16le(out, ZIP_VERSION_20);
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
        binary::write_u32le(out, ZIP_CENTRAL_DIR_SIG);
        binary::write_u16le(out, ZIP_VERSION_20); // version made by
        binary::write_u16le(out, ZIP_VERSION_20); // version needed
        binary::write_u16le(out, 0);              // flags
        binary::write_u16le(out, ZIP_METHOD_STORED);
        binary::write_u16le(out, 0);              // mod time
        binary::write_u16le(out, 0);              // mod date
        binary::write_u32le(out, e.crc);
        binary::write_u32le(out, e.size);
        binary::write_u32le(out, e.size);
        binary::write_u16le(out, e.name.len as u16);
        binary::write_u16le(out, 0);              // extra len
        binary::write_u16le(out, 0);              // comment len
        binary::write_u16le(out, 0);              // disk number start
        binary::write_u16le(out, 0);              // internal file attrs
        binary::write_u32le(out, 0);              // external file attrs
        binary::write_u32le(out, e.local_of);
        out.append(e.name);
    }
    let cd_size = (out.len as u32) - cd_start;

    // End of Central Directory Record (PK\x05\x06)
    binary::write_u32le(out, ZIP_EOCD_SIG);
    binary::write_u16le(out, 0);                  // disk number
    binary::write_u16le(out, 0);                  // disk with central dir
    binary::write_u16le(out, entries.len as u16); // entries on this disk
    binary::write_u16le(out, entries.len as u16); // total entries
    binary::write_u32le(out, cd_size);
    binary::write_u32le(out, cd_start);
    binary::write_u16le(out, 0);                  // comment len
    return true;
}

fn is_manifest_entry_name(name: const u8[:]) -> bool {
    return name == "manifest.json";
}

// Extracts `manifest.json` from a Bedrock `.zip` or `.mcpack` archive (supporting both
// STORED method 0 and raw DEFLATE method 8 entries via the ZIP Central Directory).
fn extract_zip_manifest(zip_data: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if zip_data.len < ZIP_EOCD_MIN_LEN { return false; }
    let sig0, ok0 = binary::read_u32le(zip_data, 0);
    if !ok0 || sig0 != ZIP_LOCAL_HEADER_SIG { return false; }

    let min_eocd = if zip_data.len > ZIP_EOCD_MAX_SEARCH { zip_data.len - ZIP_EOCD_MAX_SEARCH } else { 0 };
    var eocd_off: i64 = -1;
    var scan:     i64 = zip_data.len - ZIP_EOCD_MIN_LEN;
    while scan >= min_eocd {
        let esig, eok = binary::read_u32le(zip_data, scan);
        if eok && esig == ZIP_EOCD_SIG {
            let cmt_len_u, ok_cmt = binary::read_u16le(zip_data, scan + 20);
            let cmt_len: i64 = cmt_len_u;
            if ok_cmt && scan + ZIP_EOCD_MIN_LEN + cmt_len == zip_data.len {
                eocd_off = scan;
                break;
            }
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
    if cd_off < 0 || cd_end > eocd_off { return false; }

    var pos: i64 = cd_off;
    for _ in cd_entries_u as i64 {
        if pos + ZIP_CENTRAL_HEADER_LEN > cd_end { break; }
        let csig, ok_s = binary::read_u32le(zip_data, pos);
        if !ok_s || csig != ZIP_CENTRAL_DIR_SIG { break; }
        let method, ok_m = binary::read_u16le(zip_data, pos + 10);
        let comp_sz_u, ok_cz = binary::read_u32le(zip_data, pos + 20);
        let nlen_u, ok_nl = binary::read_u16le(zip_data, pos + 28);
        let elen_u, ok_el = binary::read_u16le(zip_data, pos + 30);
        let clen_u, ok_cl = binary::read_u16le(zip_data, pos + 32);
        let l_off_u, ok_lo = binary::read_u32le(zip_data, pos + 42);
        if !ok_m || !ok_cz || !ok_nl || !ok_el || !ok_cl || !ok_lo { break; }
        let nlen:     i64 = nlen_u;
        let next_pos: i64 = pos + ZIP_CENTRAL_HEADER_LEN + nlen + elen_u + clen_u;
        if next_pos > cd_end { break; }
        let entry_name = zip_data[(pos + ZIP_CENTRAL_HEADER_LEN)..(pos + ZIP_CENTRAL_HEADER_LEN + nlen)];
        if is_manifest_entry_name(entry_name) {
            let l_off: i64 = l_off_u;
            if l_off < 0 || l_off + ZIP_LOCAL_HEADER_LEN > zip_data.len { return false; }
            let lsig, ok_ls = binary::read_u32le(zip_data, l_off);
            let l_nlen_u, ok_ln = binary::read_u16le(zip_data, l_off + 26);
            let l_elen_u, ok_le = binary::read_u16le(zip_data, l_off + 28);
            if !ok_ls || lsig != ZIP_LOCAL_HEADER_SIG || !ok_ln || !ok_le { return false; }
            let d_start: i64 = l_off + ZIP_LOCAL_HEADER_LEN + l_nlen_u + l_elen_u;
            let d_end:   i64 = d_start + comp_sz_u;
            if d_start < 0 || d_end > zip_data.len { return false; }
            if method == ZIP_METHOD_STORED {
                let comp_sz: i64 = comp_sz_u;
                if comp_sz <= 0 || comp_sz > MAX_MANIFEST_DECOMPRESS_BYTES { return false; }
                out.append(zip_data[d_start..d_end]);
                return out.len > 0;
            }
            if method == ZIP_METHOD_DEFLATE {
                return net::flate_decompress_limit(zip_data[d_start..d_end], MAX_MANIFEST_DECOMPRESS_BYTES, out) && out.len > 0;
            }
            return false;
        }
        pos = next_pos;
    }
    return false;
}
