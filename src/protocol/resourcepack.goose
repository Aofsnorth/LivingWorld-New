// Resource pack manifest & SHA-256 content hash registry.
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
