// Milestone 7: Deterministic Java 26.3 RP (97.1) <-> Bedrock 26.66 RP Translation Planner.
//
// Public invariants:
// - Hard DAG rule: leaf `plugin` package only (`std` + intra-package `plugin.registry`);
//   zero imports from other `src/` packages.
// - Zero heap allocation: all model, sound, and lang tables use fixed-capacity inline storage.
// - Texture path normalization rejects `..` traversal and preserves namespace isolation.
// - Model registration rejects duplicate `(ns, key)` or `(base_item, custom_model_data)` conflicts.
namespace plugin;

import std;
import plugin.registry;

const JAVA_RP_FORMAT_MAJOR:      u16 = 97;
const JAVA_RP_FORMAT_MINOR:      u16 = 1;
const BEDROCK_RP_FORMAT_VERSION: u16 = 2;

const MAX_MODEL_MAPPINGS: i64 = 128;
const MAX_SOUND_MAPPINGS: i64 = 64;
const MAX_LANG_MAPPINGS:  i64 = 128;

struct PackModelMapping {
    ns:                 u8[..32] = "",
    key:                u8[..64] = "",
    base_item:          u8[..48] = "",
    custom_model_data:  i32      = 0,
    java_model_path:    u8[..96] = "",
    bedrock_attachable: u8[..96] = "",
    active:             bool     = false,
}

struct PackSoundMapping {
    java_event:    u8[..64] = "",
    bedrock_event: u8[..64] = "",
    sound_path:    u8[..96] = "",
    volume:        f32      = 1.0,
    pitch:         f32      = 1.0,
    active:        bool     = false,
}

struct PackLangMapping {
    java_key:    u8[..64]  = "",
    bedrock_key: u8[..64]  = "",
    value:       u8[..128] = "",
    active:      bool      = false,
}

struct PackTranslationPlan {
    java_rp_major:     u16                     = JAVA_RP_FORMAT_MAJOR,
    java_rp_minor:     u16                     = JAVA_RP_FORMAT_MINOR,
    bedrock_rp_format: u16                     = BEDROCK_RP_FORMAT_VERSION,
    models:            PackModelMapping[..128] = [],
    sounds:            PackSoundMapping[..64]  = [],
    langs:             PackLangMapping[..128]  = [],
}

// ==================== Internal String Helpers ====================

fn pt_starts_with(src: const u8[:], prefix: const u8[:]) -> bool {
    if src.len < prefix.len { return false; }
    for i in prefix.len {
        if src[i] != prefix[i] { return false; }
    }
    return true;
}

fn pt_ends_with(src: const u8[:], suffix: const u8[:]) -> bool {
    if src.len < suffix.len { return false; }
    let off = src.len - suffix.len;
    for i in suffix.len {
        if src[off + i] != suffix[i] { return false; }
    }
    return true;
}

fn pt_has_traversal(path: const u8[:]) -> bool {
    var i: i64 = 0;
    while i < path.len {
        if path[i] == 0 || path[i] == 92 { return true; }
        if path[i] == 46 && i + 1 < path.len && path[i + 1] == 46 { return true; }
        i++;
    }
    return false;
}

fn pt_append_64(dst: u8[..64]&, src: const u8[:]) -> bool {
    if dst.len + src.len > 64 { return false; }
    for i in src.len { dst.push(src[i]); }
    return true;
}

fn pt_append_128(dst: u8[..128]&, src: const u8[:]) -> bool {
    if dst.len + src.len > 128 { return false; }
    for i in src.len { dst.push(src[i]); }
    return true;
}

fn pt_append_range_128(dst: u8[..128]&, src: const u8[:], start: i64, end_idx: i64) -> bool {
    if start < 0 || end_idx < start || end_idx > src.len { return false; }
    let n = end_idx - start;
    if dst.len + n > 128 { return false; }
    for i in n { dst.push(src[start + i]); }
    return true;
}

fn pt_append_range_64(dst: u8[..64]&, src: const u8[:], start: i64, end_idx: i64) -> bool {
    if start < 0 || end_idx < start || end_idx > src.len { return false; }
    let n = end_idx - start;
    if dst.len + n > 64 { return false; }
    for i in n { dst.push(src[start + i]); }
    return true;
}

// ==================== Texture Path Normalizer ====================

// Converts `assets/<ns>/textures/<subpath>[.png]` -> `textures/[<ns>/]<mapped_subpath>`.
// Maps Java `item/` -> `items/` and `block/` -> `blocks/`, stripping `.png`.
fn normalize_java_to_bedrock_texture(java_path: const u8[:], out: u8[..128]&) -> bool {
    out.clear();
    if java_path.len == 0 || pt_has_traversal(java_path) { return false; }
    if !pt_starts_with(java_path, "assets/") { return false; }
    var ns_end: i64 = -1;
    var i:      i64 = 7;
    while i < java_path.len {
        if java_path[i] == 47 { ns_end = i; break; }
        i++;
    }
    if ns_end <= 7 { return false; }
    var ns_buf: u8[..32] = "";
    let ns_len = ns_end - 7;
    if ns_len > 32 { return false; }
    for j in ns_len { ns_buf.push(java_path[7 + j]); }
    if !is_valid_namespace(ns_buf) { return false; }

    let tex_prefix: const u8[:] = "/textures/";
    if ns_end + tex_prefix.len >= java_path.len { return false; }
    for j in tex_prefix.len {
        if java_path[ns_end + j] != tex_prefix[j] { return false; }
    }
    var sub_start = ns_end + tex_prefix.len;
    var sub_end = java_path.len;
    if pt_ends_with(java_path, ".png") && sub_end - sub_start >= 4 {
        sub_end = sub_end - 4;
    }
    if sub_end <= sub_start || java_path[sub_start] == 47 || java_path[sub_end - 1] == 47 {
        return false;
    }

    if !pt_append_128(out, "textures/") { out.clear(); return false; }
    if !bytes_eq(ns_buf, "minecraft") {
        if !pt_append_128(out, ns_buf) || !pt_append_128(out, "/") { out.clear(); return false; }
    }
    let rem = sub_end - sub_start;
    if rem >= 5 && java_path[sub_start] == 105 && java_path[sub_start + 1] == 116 && java_path[sub_start + 2] == 101 && java_path[sub_start + 3] == 109 && java_path[sub_start + 4] == 47 {
        if !pt_append_128(out, "items/") { out.clear(); return false; }
        sub_start = sub_start + 5;
    } else if rem >= 6 && java_path[sub_start] == 98 && java_path[sub_start + 1] == 108 && java_path[sub_start + 2] == 111 && java_path[sub_start + 3] == 99 && java_path[sub_start + 4] == 107 && java_path[sub_start + 5] == 47 {
        if !pt_append_128(out, "blocks/") { out.clear(); return false; }
        sub_start = sub_start + 6;
    }
    if !pt_append_range_128(out, java_path, sub_start, sub_end) {
        out.clear();
        return false;
    }
    return true;
}

// Converts `textures/<subpath>[.png]` -> `assets/<default_ns>/textures/<mapped_subpath>.png`.
// Maps Bedrock `items/` -> `item/` and `blocks/` -> `block/`.
fn normalize_bedrock_to_java_texture(
    bedrock_path: const u8[:],
    default_ns:   const u8[:],
    out:          u8[..128]&,
) -> bool {
    out.clear();
    if bedrock_path.len == 0 || pt_has_traversal(bedrock_path) || !is_valid_namespace(default_ns) {
        return false;
    }
    if !pt_starts_with(bedrock_path, "textures/") { return false; }
    var sub_start: i64 = 9;
    var sub_end = bedrock_path.len;
    if pt_ends_with(bedrock_path, ".png") && sub_end - sub_start >= 4 {
        sub_end = sub_end - 4;
    }
    if sub_end <= sub_start || bedrock_path[sub_start] == 47 || bedrock_path[sub_end - 1] == 47 {
        return false;
    }

    if !pt_append_128(out, "assets/") || !pt_append_128(out, default_ns) || !pt_append_128(out, "/textures/") {
        out.clear();
        return false;
    }
    let rem = sub_end - sub_start;
    if rem >= 6 && bedrock_path[sub_start] == 105 && bedrock_path[sub_start + 1] == 116 && bedrock_path[sub_start + 2] == 101 && bedrock_path[sub_start + 3] == 109 && bedrock_path[sub_start + 4] == 115 && bedrock_path[sub_start + 5] == 47 {
        if !pt_append_128(out, "item/") { out.clear(); return false; }
        sub_start = sub_start + 6;
    } else if rem >= 7 && bedrock_path[sub_start] == 98 && bedrock_path[sub_start + 1] == 108 && bedrock_path[sub_start + 2] == 111 && bedrock_path[sub_start + 3] == 99 && bedrock_path[sub_start + 4] == 107 && bedrock_path[sub_start + 5] == 115 && bedrock_path[sub_start + 6] == 47 {
        if !pt_append_128(out, "block/") { out.clear(); return false; }
        sub_start = sub_start + 7;
    }
    if !pt_append_range_128(out, bedrock_path, sub_start, sub_end) || !pt_append_128(out, ".png") {
        out.clear();
        return false;
    }
    return true;
}

// ==================== Sound Key Mapper ====================

// Maps Java `sounds.json` `(ns, key)` -> Bedrock `sound_definitions.json` dot-separated key.
fn map_java_sound_to_bedrock(ns: const u8[:], java_sound_key: const u8[:], out: u8[..64]&) -> bool {
    out.clear();
    if !is_valid_namespace(ns) || java_sound_key.len == 0 { return false; }
    if !bytes_eq(ns, "minecraft") {
        if !pt_append_64(out, ns) || !pt_append_64(out, ".") { out.clear(); return false; }
    }
    if out.len + java_sound_key.len > 64 { out.clear(); return false; }
    for i in java_sound_key.len {
        let ch = ascii_lower(java_sound_key[i]);
        if ch == 47 || ch == 58 {
            out.push(46);
        } else {
            out.push(ch);
        }
    }
    return true;
}

// Maps Bedrock `sound_definitions.json` key -> Java `(out_ns, out_key)`.
fn map_bedrock_sound_to_java(
    bedrock_sound_key: const u8[:],
    out_ns:            u8[..32]&,
    out_key:           u8[..64]&,
) -> bool {
    out_ns.clear();
    out_key.clear();
    if bedrock_sound_key.len == 0 || bedrock_sound_key.len > 64 { return false; }
    var dot: i64 = -1;
    for i in bedrock_sound_key.len {
        if bedrock_sound_key[i] == 46 { dot = i; break; }
    }
    if dot <= 0 || dot >= bedrock_sound_key.len - 1 || dot > 32 {
        let mc: const u8[:] = "minecraft";
        for i in mc.len { out_ns.push(mc[i]); }
        return pt_append_64(out_key, bedrock_sound_key);
    }
    for i in dot { out_ns.push(ascii_lower(bedrock_sound_key[i])); }
    if !is_valid_namespace(out_ns) { out_ns.clear(); return false; }
    return pt_append_range_64(out_key, bedrock_sound_key, dot + 1, bedrock_sound_key.len);
}

// ==================== Lang Key Translator ====================

// Translates Java lang key (`item.<ns>.<id>`, `block.<ns>.<id>`, `entity.<ns>.<id>`)
// to Bedrock `.lang` key (`item.<ns>:<id>.name`, `tile.<ns>:<id>.name`, `entity.<ns>:<id>.name`).
fn translate_java_lang_key_to_bedrock(java_key: const u8[:], out: u8[..64]&) -> bool {
    out.clear();
    if java_key.len == 0 || java_key.len > 64 { return false; }
    var kind_off:   i64         = 0;
    var bed_prefix: const u8[:] = "";
    if pt_starts_with(java_key, "item.") {
        kind_off = 5;
        bed_prefix = "item.";
    } else if pt_starts_with(java_key, "block.") {
        kind_off = 6;
        bed_prefix = "tile.";
    } else if pt_starts_with(java_key, "entity.") {
        kind_off = 7;
        bed_prefix = "entity.";
    } else {
        return pt_append_64(out, java_key);
    }
    var dot2: i64 = -1;
    var i = kind_off;
    while i < java_key.len {
        if java_key[i] == 46 { dot2 = i; break; }
        i++;
    }
    if dot2 <= kind_off || dot2 >= java_key.len - 1 {
        return pt_append_64(out, java_key);
    }
    var ns_buf: u8[..32] = "";
    let ns_len = dot2 - kind_off;
    if ns_len > 32 { return false; }
    for j in ns_len { ns_buf.push(java_key[kind_off + j]); }
    if !pt_append_64(out, bed_prefix) { out.clear(); return false; }
    if !bytes_eq(ns_buf, "minecraft") {
        if !pt_append_64(out, ns_buf) || !pt_append_64(out, ":") { out.clear(); return false; }
    }
    if !pt_append_range_64(out, java_key, dot2 + 1, java_key.len) || !pt_append_64(out, ".name") {
        out.clear();
        return false;
    }
    return true;
}

// Translates Bedrock `.lang` key (`item/tile/entity.<ns>:<id>.name`) to Java `en_us.json` key.
fn translate_bedrock_lang_key_to_java(bedrock_key: const u8[:], out: u8[..64]&) -> bool {
    out.clear();
    if bedrock_key.len == 0 || bedrock_key.len > 64 { return false; }
    if !pt_ends_with(bedrock_key, ".name") {
        return pt_append_64(out, bedrock_key);
    }
    let body_end = bedrock_key.len - 5;
    var off:         i64         = 0;
    var java_prefix: const u8[:] = "";
    if pt_starts_with(bedrock_key, "item.") {
        off = 5;
        java_prefix = "item.";
    } else if pt_starts_with(bedrock_key, "tile.") {
        off = 5;
        java_prefix = "block.";
    } else if pt_starts_with(bedrock_key, "entity.") {
        off = 7;
        java_prefix = "entity.";
    } else {
        return pt_append_64(out, bedrock_key);
    }
    if body_end <= off { return false; }
    var colon: i64 = -1;
    var i = off;
    while i < body_end {
        if bedrock_key[i] == 58 { colon = i; break; }
        i++;
    }
    if !pt_append_64(out, java_prefix) { out.clear(); return false; }
    if colon >= 0 {
        if colon <= off || colon >= body_end - 1 {
            out.clear();
            return false;
        }
        if !pt_append_range_64(out, bedrock_key, off, colon)
            || !pt_append_64(out, ".")
            || !pt_append_range_64(out, bedrock_key, colon + 1, body_end)
        {
            out.clear();
            return false;
        }
        return true;
    }
    if !pt_append_64(out, "minecraft.") || !pt_append_range_64(out, bedrock_key, off, body_end) {
        out.clear();
        return false;
    }
    return true;
}

// ==================== Plan Table Operations ====================

fn find_pack_model_by_id(plan: PackTranslationPlan&, ns: const u8[:], key: const u8[:]) -> i32 {
    for i in plan.models.len {
        if plan.models[i].active && bytes_eq(plan.models[i].ns, ns) && bytes_eq(plan.models[i].key, key) {
            return i as i32;
        }
    }
    return -1;
}

fn find_pack_model_by_cmd(plan: PackTranslationPlan&, base_item: const u8[:], cmd: i32) -> i32 {
    for i in plan.models.len {
        if plan.models[i].active && plan.models[i].custom_model_data == cmd && bytes_eq(plan.models[i].base_item, base_item) {
            return i as i32;
        }
    }
    return -1;
}

fn register_pack_model(
    plan:               PackTranslationPlan&,
    ns:                 const u8[:],
    key:                const u8[:],
    base_item:          const u8[:],
    custom_model_data:  i32,
    java_model_path:    const u8[:],
    bedrock_attachable: const u8[:],
) -> i32 {
    if !is_valid_namespace(ns) || !is_valid_key(key) || base_item.len == 0 || base_item.len > 48 {
        return REG_ERR_INVALID_ARG;
    }
    if custom_model_data <= 0 || java_model_path.len > 96 || bedrock_attachable.len > 96 {
        return REG_ERR_INVALID_ARG;
    }
    if pt_has_traversal(java_model_path) || pt_has_traversal(bedrock_attachable) {
        return REG_ERR_INVALID_ARG;
    }
    if find_pack_model_by_id(plan, ns, key) >= 0 || find_pack_model_by_cmd(plan, base_item, custom_model_data) >= 0 {
        return REG_ERR_DUPLICATE;
    }
    if plan.models.len >= MAX_MODEL_MAPPINGS { return REG_ERR_FULL; }
    var m = PackModelMapping { custom_model_data: custom_model_data, active: true };
    for i in ns.len { m.ns.push(ns[i]); }
    for i in key.len { m.key.push(key[i]); }
    for i in base_item.len { m.base_item.push(base_item[i]); }
    for i in java_model_path.len { m.java_model_path.push(java_model_path[i]); }
    for i in bedrock_attachable.len { m.bedrock_attachable.push(bedrock_attachable[i]); }
    let idx = plan.models.len;
    plan.models.push(m);
    return idx as i32;
}

fn register_pack_sound(
    plan:          PackTranslationPlan&,
    java_event:    const u8[:],
    bedrock_event: const u8[:],
    sound_path:    const u8[:],
    volume:        f32,
    pitch:         f32,
) -> i32 {
    if java_event.len == 0 || java_event.len > 64 || bedrock_event.len == 0 || bedrock_event.len > 64 || sound_path.len > 96 {
        return REG_ERR_INVALID_ARG;
    }
    if pt_has_traversal(sound_path) {
        return REG_ERR_INVALID_ARG;
    }
    for i in plan.sounds.len {
        if plan.sounds[i].active && bytes_eq(plan.sounds[i].java_event, java_event) {
            return REG_ERR_DUPLICATE;
        }
    }
    if plan.sounds.len >= MAX_SOUND_MAPPINGS { return REG_ERR_FULL; }
    var s = PackSoundMapping { volume: volume, pitch: pitch, active: true };
    for i in java_event.len { s.java_event.push(java_event[i]); }
    for i in bedrock_event.len { s.bedrock_event.push(bedrock_event[i]); }
    for i in sound_path.len { s.sound_path.push(sound_path[i]); }
    let idx = plan.sounds.len;
    plan.sounds.push(s);
    return idx as i32;
}

fn register_pack_lang(plan: PackTranslationPlan&, java_key: const u8[:], value: const u8[:]) -> i32 {
    if java_key.len == 0 || java_key.len > 64 || value.len > 128 { return REG_ERR_INVALID_ARG; }
    for i in plan.langs.len {
        if plan.langs[i].active && bytes_eq(plan.langs[i].java_key, java_key) {
            return REG_ERR_DUPLICATE;
        }
    }
    if plan.langs.len >= MAX_LANG_MAPPINGS { return REG_ERR_FULL; }
    var entry = PackLangMapping { active: true };
    if !translate_java_lang_key_to_bedrock(java_key, entry.bedrock_key) {
        return REG_ERR_INVALID_ARG;
    }
    for i in java_key.len { entry.java_key.push(java_key[i]); }
    for i in value.len { entry.value.push(value[i]); }
    let idx = plan.langs.len;
    plan.langs.push(entry);
    return idx as i32;
}
