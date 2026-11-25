// 1:1 port of Minecraft 26.3 (Protocol 777) synchronized registries (32) & vanilla tags (15 sections, 773 tags).
// Pre-encoded wire blobs stored in src/native/data/lw_java_26_3_sync.c for zero-overhead Configuration sync.
namespace java_registries;

import std;

const REGISTRY_COUNT:    i32 = 32;
const TAG_SECTION_COUNT: i32 = 15;

extern fn encode_all_registries(out: u8[>..]&) = "lw_java26_append_registries";
extern fn encode_update_tags(out: u8[>..]&) = "lw_java26_append_tags";
