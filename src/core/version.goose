// LivingWorld version identity, edition negotiation, dynamic registry, and capability bitset.
// 1:1 parity with LivingWorld internal/version/version.go.
//
// Public invariants:
// - Exclusive single-target defaults: Java `26.3` (Protocol `777`, DataVersion `5023`, DP `121.0`, RP `97.1`)
//   and Bedrock `26.66` (`1.26.66`, Protocol `2225`, BDS `1.26.66.1`).
// - Runtime registry is lazily initialized on first query, capped at `MAX_REGISTERED_VERSIONS = 16`,
//   and enforces unique `label` strings on `register_version`.
// - `resolve` performs exact protocol matching per `Edition`; `sorted_builds` appends bytewise-sorted tokens to `out`.
namespace version;

import std;

enum Edition {
    Java,
    Bedrock,
}

fn edition_name(e: Edition) -> const u8[:] {
    return match e {
        Java => "java",
        Bedrock => "bedrock",
    };
}

const JAVA_VERSION = "26.3";
const JAVA_PROTOCOL:           i32 = 777;
const JAVA_DATA_VERSION:       i32 = 5023;
const JAVA_DATAPACK_MAJOR:     i32 = 121;
const JAVA_DATAPACK_MINOR:     i32 = 0;
const JAVA_RESOURCEPACK_MAJOR: i32 = 97;
const JAVA_RESOURCEPACK_MINOR: i32 = 1;

const BEDROCK_VERSION = "26.66";
const BEDROCK_FULL_VERSION = "1.26.66";
const BEDROCK_PROTOCOL: i32 = 2225;
const BEDROCK_BDS_VERSION = "1.26.66.1";

const CAP_CUSTOM_PLAYER_MODELS: u32 = 1;
const CAP_NETHER_UPDATE_NOTES:  u32 = 2;

struct LWVersion {
    label:            u8[..16] = "",
    java_protocol:    i32      = 0,
    java_builds:      u8[..48] = "",
    bedrock_protocol: i32      = 0,
    bedrock_builds:   u8[..48] = "",
    capabilities:     u32      = 0,
    changelog_url:    u8[..96] = "",
}

const MAX_REGISTERED_VERSIONS: i64 = 16;

var g_build_tag:  u8[..64]        = "dev";
var g_reg_inited: bool            = false;
var g_registry:   LWVersion[..16] = [];

fn has_cap(v: LWVersion, cap: u32) -> bool {
    return (v.capabilities & cap) != 0;
}

fn build_tag() -> const u8[:] {
    if g_build_tag.len == 0 { return "dev"; }
    return g_build_tag;
}

fn set_build_tag(tag: const u8[:]) {
    g_build_tag.clear();
    if tag.len == 0 {
        g_build_tag.append("dev");
        return;
    }
    let n = if tag.len < 64 { tag.len } else { 64 };
    for i in n { g_build_tag.push(tag[i]); }
}

fn default_current_version() -> LWVersion {
    return LWVersion {
        label:            "26.3/26.66",
        java_protocol:    JAVA_PROTOCOL,
        java_builds:      "26.3",
        bedrock_protocol: BEDROCK_PROTOCOL,
        bedrock_builds:   "26.66",
        capabilities:     CAP_CUSTOM_PLAYER_MODELS | CAP_NETHER_UPDATE_NOTES,
        changelog_url:    "https://github.com/Aofsnorth/LivingWorld-New/releases/tag/v26.3-26.66",
    };
}

fn ensure_registry() {
    if g_reg_inited { return; }
    g_reg_inited = true;
    g_registry.clear();
    g_registry.push(default_current_version());
}

fn reset_versions() {
    g_reg_inited = false;
    ensure_registry();
}

// Append a new LWVersion to the runtime registry (matches Go RegisterVersion).
fn register_version(v: LWVersion) -> bool {
    ensure_registry();
    if g_registry.len >= MAX_REGISTERED_VERSIONS { return false; }
    for existing in g_registry {
        if existing.label == v.label { return false; }
    }
    g_registry.push(v);
    return true;
}

fn current() -> LWVersion {
    ensure_registry();
    if g_registry.len > 0 { return g_registry[0]; }
    return default_current_version();
}

fn supported_count() -> i64 {
    ensure_registry();
    return g_registry.len;
}

fn supported_at(idx: i64) -> LWVersion, bool {
    ensure_registry();
    if idx < 0 || idx >= g_registry.len { return default_current_version(), false; }
    return g_registry[idx], true;
}

fn supported_list(out: LWVersion[>..]&) {
    ensure_registry();
    for v in g_registry {
        out.push(v);
    }
}

// Exact protocol negotiation against registered versions (Java 26.3 / 777 & Bedrock 26.66 / 2225).
fn resolve(e: Edition, proto: i32) -> LWVersion, bool {
    ensure_registry();
    if proto <= 0 { return current(), false; }
    for v in g_registry {
        match e {
            Java => {
                if v.java_protocol == proto {
                    return v, true;
                }
            },
            Bedrock => {
                if v.bedrock_protocol == proto {
                    return v, true;
                }
            },
        }
    }
    return current(), false;
}

fn java_protocol_for(release_id: const u8[:]) -> i32, bool {
    if release_id == "26.3" { return JAVA_PROTOCOL, true; }
    return 0, false;
}

// Return supported Java Edition release IDs in sorted order.
fn known_java_releases(out: u8[..16][>..]&) {
    out.push("26.3");
}

fn str_less_ver(a: const u8[:], b: const u8[:]) -> bool {
    let n = if a.len < b.len { a.len } else { b.len };
    for i in n {
        if a[i] != b[i] { return a[i] < b[i]; }
    }
    return a.len < b.len;
}

// Return sorted build identifiers for the current LWVersion's edition (matches Go SortedBuilds).
fn sorted_builds(e: Edition, out: u8[..32][>..]&) {
    let cur = current();
    let raw: const u8[:] = match e {
        Java => cur.java_builds,
        Bedrock => cur.bedrock_builds,
    };
    let start = out.len;
    var pos: i64 = 0;
    while pos < raw.len {
        var end = pos;
        while end < raw.len && raw[end] != ',' { end++; }
        if end > pos {
            var item: u8[..32] = "";
            let n = if end - pos < 32 { end - pos } else { 32 };
            for k in n { item.push(raw[pos + k]); }
            out.push(item);
        }
        pos = end + 1;
    }
    var i = start + 1;
    while i < out.len {
        var j = i;
        while j > start && str_less_ver(out[j], out[j - 1]) {
            let tmp = out[j - 1];
            out[j - 1] = out[j];
            out[j] = tmp;
            j--;
        }
        i++;
    }
}

fn print_version_matrix(app_ver: const u8[:], build_date: const u8[:]) {
    ensure_registry();
    let cur = current();
    print("LivingWorld v", app_ver, " (tag: ", build_tag(), ", build: ", build_date, ")");
    print("Current LWVersion: ", cur.label);
    print("edition\tlabel\tprotocol\tbuilds");
    for v in g_registry {
        print("java\t", v.label, "\t", v.java_protocol, "\t", v.java_builds);
        print("bedrock\t", v.label, "\t", v.bedrock_protocol, "\t", v.bedrock_builds);
    }
}
