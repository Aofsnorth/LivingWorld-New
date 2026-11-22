// LivingWorld version identity, edition negotiation, and capability bitset.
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
    label:            u8[..16],
    java_protocol:    i32,
    java_builds:      u8[..48],
    bedrock_protocol: i32,
    bedrock_builds:   u8[..48],
    capabilities:     u32,
    changelog_url:    u8[..96],
}

fn has_cap(v: LWVersion, cap: u32) -> bool {
    return (v.capabilities & cap) != 0;
}

fn current() -> LWVersion {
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

fn supported() -> LWVersion[2] {
    return [
        current(),
        LWVersion {
            label:            "26 (A)",
            java_protocol:    775,
            java_builds:      "26.1,26.2",
            bedrock_protocol: 1001,
            bedrock_builds:   "26.32",
            capabilities:     CAP_CUSTOM_PLAYER_MODELS,
            changelog_url:    "https://github.com/Aofsnorth/LivingWorld-New/releases/tag/v26-A",
        },
    ];
}

// Exact protocol negotiation: returns matching LWVersion and true, or zeroed and false.
fn resolve(e: Edition, proto: i32) -> LWVersion, bool {
    let all = supported();
    for v in all {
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

fn print_version_matrix(app_ver: const u8[:], build_date: const u8[:]) {
    let cur = current();
    print("LivingWorld v", app_ver, " (build: ", build_date, ")");
    print("Current LWVersion: ", cur.label);
    print("edition\tlabel\tprotocol\tbuilds");
    let all = supported();
    for v in all {
        print("java\t", v.label, "\t", v.java_protocol, "\t", v.java_builds);
        print("bedrock\t", v.label, "\t", v.bedrock_protocol, "\t", v.bedrock_builds);
    }
}
