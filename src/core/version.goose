// LivingWorld version identity, edition negotiation, dynamic registry, and capability bitset.
// 1:1 parity with LivingWorld internal/version/version.go.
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
        label:            "26 (B)",
        java_protocol:    777,
        java_builds:      "26.3",
        bedrock_protocol: 2193,
        bedrock_builds:   "1.26.50,26.52",
        capabilities:     CAP_CUSTOM_PLAYER_MODELS | CAP_NETHER_UPDATE_NOTES,
        changelog_url:    "https://github.com/Aofsnorth/LivingWorld-New/releases/tag/v26-B",
    };
}

fn default_legacy_version() -> LWVersion {
    return LWVersion {
        label:            "26 (A)",
        java_protocol:    775,
        java_builds:      "26.1,26.2",
        bedrock_protocol: 1001,
        bedrock_builds:   "26.32",
        capabilities:     CAP_CUSTOM_PLAYER_MODELS,
        changelog_url:    "https://github.com/Aofsnorth/LivingWorld-New/releases/tag/v26-A",
    };
}

fn ensure_registry() {
    if g_reg_inited { return; }
    g_reg_inited = true;
    g_registry.clear();
    g_registry.push(default_current_version());
    g_registry.push(default_legacy_version());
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

fn supported() -> LWVersion[2] {
    ensure_registry();
    return [
        if g_registry.len > 0 { g_registry[0] } else { default_current_version() },
        if g_registry.len > 1 { g_registry[1] } else { default_legacy_version() },
    ];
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

// Exact protocol negotiation against all registered versions.
fn resolve(e: Edition, proto: i32) -> LWVersion, bool {
    ensure_registry();
    for v in g_registry {
        match e {
            Java => {
                if v.java_protocol == proto || (v.java_protocol == 775 && proto == 776) {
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
    if release_id == "1.21.9" { return 773, true; }
    if release_id == "1.21.11" { return 774, true; }
    if release_id == "26.1" { return 775, true; }
    if release_id == "26.2" { return 776, true; }
    if release_id == "26.3" { return 777, true; }
    return 0, false;
}

// Return all known Java Edition release IDs in sorted order (matches Go KnownJavaReleases).
fn known_java_releases(out: u8[..16][>..]&) {
    out.push("1.21.11");
    out.push("1.21.9");
    out.push("26.1");
    out.push("26.2");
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
