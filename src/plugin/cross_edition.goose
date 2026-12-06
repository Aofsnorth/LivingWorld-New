// Milestone 7: Client Capability Negotiation & Cross-Edition Content Translation.
//
// Public invariants:
// - Hard DAG rule: leaf `plugin` package only (`std` + intra-package `plugin.registry`);
//   zero imports from other `src/` packages.
// - Zero heap allocation: all cross-edition mappings live in fixed-capacity inline storage
//   (`MAX_CROSS_MAPPINGS = 128`).
// - Exclusive targets: Minecraft Java Edition `26.3` (Protocol `777`) and Minecraft Bedrock
//   Edition `26.66` (Protocol `2225`).
namespace plugin;

import std;
import plugin.registry;

// ==================== Edition Identifiers ====================

const EDITION_JAVA_26_3:     u8 = 1;
const EDITION_BEDROCK_26_66: u8 = 2;

// ==================== Client Capability Bitmasks ====================

const CLIENT_CAP_CUSTOM_BLOCKS:   u32 = 1;
const CLIENT_CAP_CUSTOM_ITEMS:    u32 = 2;
const CLIENT_CAP_RESOURCE_PACK:   u32 = 4;
const CLIENT_CAP_CUSTOM_FORMS:    u32 = 8;
const CLIENT_CAP_CUSTOM_CHANNELS: u32 = 16;
const CLIENT_CAP_OFFHAND_FULL:    u32 = 32;

fn client_has_cap(caps: u32, flag: u32) -> bool {
    if flag == 0 { return false; }
    return (caps & flag) == flag;
}

// Computes the negotiated client capability bitmask for the given edition and active pack state.
// - Java 26.3: always supports custom channels and full offhand; Resource Pack enables custom
//   item models (`custom_model_data`) and paired RP+BP enables negotiated custom block visuals.
// - Bedrock 26.66: always supports native custom forms; Resource Pack enables RP assets,
//   Behavior Pack enables custom channels, and paired RP+BP enables data-driven custom blocks/items.
fn negotiate_client_caps(edition: u8, has_rp: bool, has_bp: bool) -> u32 {
    var caps: u32 = 0;
    if edition == EDITION_JAVA_26_3 {
        caps = caps | CLIENT_CAP_CUSTOM_CHANNELS | CLIENT_CAP_OFFHAND_FULL;
        if has_rp {
            caps = caps | CLIENT_CAP_RESOURCE_PACK | CLIENT_CAP_CUSTOM_ITEMS;
            if has_bp {
                caps = caps | CLIENT_CAP_CUSTOM_BLOCKS;
            }
        }
        return caps;
    }
    if edition == EDITION_BEDROCK_26_66 {
        caps = caps | CLIENT_CAP_CUSTOM_FORMS;
        if has_rp {
            caps = caps | CLIENT_CAP_RESOURCE_PACK;
        }
        if has_bp {
            caps = caps | CLIENT_CAP_CUSTOM_CHANNELS;
        }
        if has_rp && has_bp {
            caps = caps | CLIENT_CAP_CUSTOM_BLOCKS | CLIENT_CAP_CUSTOM_ITEMS;
        }
        return caps;
    }
    return 0;
}

// ==================== Cross-Edition Content Translation ====================

const MAX_CROSS_MAPPINGS: i64 = 128;

struct CrossEditionMapping {
    ns:                     u8[..32] = "",
    key:                    u8[..64] = "",
    content_kind:           u8       = 0,
    java_fallback_state:    u16      = 0,
    java_custom_model_data: i32      = 0,
    bedrock_fallback_id:    u16      = 0,
    requires_rp:            bool     = false,
    active:                 bool     = false,
}

struct CrossEditionTranslator {
    mappings: CrossEditionMapping[..128] = [],
}

// Finds an active cross-edition mapping matching `(kind, ns, key)`.
// Returns the slot index (>= 0) if found, or `-1` otherwise.
fn find_cross_mapping(
    tr:   CrossEditionTranslator&,
    kind: u8,
    ns:   const u8[:],
    key:  const u8[:],
) -> i32 {
    if kind > CONTENT_KIND_MAX || ns.len == 0 || key.len == 0 {
        return -1;
    }
    for i in tr.mappings.len {
        if tr.mappings[i].active && tr.mappings[i].content_kind == kind {
            if bytes_eq(tr.mappings[i].ns, ns) && bytes_eq(tr.mappings[i].key, key) {
                return i as i32;
            }
        }
    }
    return -1;
}

// Registers a cross-edition fallback/translation mapping for `(kind, ns, key)`.
// Returns the assigned slot index (>= 0) on success, or a negative `REG_ERR_*` code.
fn register_cross_mapping(
    tr:                     CrossEditionTranslator&,
    kind:                   u8,
    ns:                     const u8[:],
    key:                    const u8[:],
    java_fallback_state:    u16,
    java_custom_model_data: i32,
    bedrock_fallback_id:    u16,
    requires_rp:            bool,
) -> i32 {
    if kind > CONTENT_KIND_MAX || !is_valid_namespace(ns) || !is_valid_key(key) {
        return REG_ERR_INVALID_ARG;
    }
    if find_cross_mapping(tr, kind, ns, key) >= 0 {
        return REG_ERR_DUPLICATE;
    }

    var slot: i64 = -1;
    for i in tr.mappings.len {
        if !tr.mappings[i].active {
            slot = i;
            break;
        }
    }
    if slot < 0 && tr.mappings.len >= MAX_CROSS_MAPPINGS {
        return REG_ERR_FULL;
    }

    var m = CrossEditionMapping {
        ns:                     "",
        key:                    "",
        content_kind:           kind,
        java_fallback_state:    java_fallback_state,
        java_custom_model_data: java_custom_model_data,
        bedrock_fallback_id:    bedrock_fallback_id,
        requires_rp:            requires_rp,
        active:                 true,
    };
    for i in ns.len { m.ns.push(ns[i]); }
    for i in key.len { m.key.push(key[i]); }

    if slot >= 0 {
        tr.mappings[slot] = m;
        return slot as i32;
    }
    let idx = tr.mappings.len;
    tr.mappings.push(m);
    return idx as i32;
}

// Resolves Java `26.3` fallback block/item state and `custom_model_data` for `(kind, ns, key)`.
// Returns `true` if an active mapping was found; zeroes outputs and returns `false` otherwise.
fn resolve_java_fallback(
    tr:        CrossEditionTranslator&,
    kind:      u8,
    ns:        const u8[:],
    key:       const u8[:],
    out_state: u16&,
    out_cmd:   i32&,
) -> bool {
    let idx = find_cross_mapping(tr, kind, ns, key);
    if idx < 0 {
        out_state = 0;
        out_cmd = 0;
        return false;
    }
    out_state = tr.mappings[idx].java_fallback_state;
    out_cmd = tr.mappings[idx].java_custom_model_data;
    return true;
}

// Resolves Bedrock `26.66` fallback runtime/item ID for `(kind, ns, key)`.
// Returns `true` if an active mapping was found; zeroes `out_id` and returns `false` otherwise.
fn resolve_bedrock_fallback(
    tr:     CrossEditionTranslator&,
    kind:   u8,
    ns:     const u8[:],
    key:    const u8[:],
    out_id: u16&,
) -> bool {
    let idx = find_cross_mapping(tr, kind, ns, key);
    if idx < 0 {
        out_id = 0;
        return false;
    }
    out_id = tr.mappings[idx].bedrock_fallback_id;
    return true;
}

// Returns `true` if a client with negotiated `caps` can render/handle mapping `m`.
fn can_client_render_mapping(m: CrossEditionMapping&, caps: u32) -> bool {
    if !m.active || caps == 0 || m.content_kind > CONTENT_KIND_MAX {
        return false;
    }
    if m.requires_rp && !client_has_cap(caps, CLIENT_CAP_RESOURCE_PACK) {
        return false;
    }
    if m.content_kind == CONTENT_CHANNEL {
        return client_has_cap(caps, CLIENT_CAP_CUSTOM_CHANNELS);
    }
    let is_java = client_has_cap(caps, CLIENT_CAP_OFFHAND_FULL);
    let is_bedrock = client_has_cap(caps, CLIENT_CAP_CUSTOM_FORMS);
    if m.content_kind == CONTENT_BLOCK {
        if client_has_cap(caps, CLIENT_CAP_CUSTOM_BLOCKS) {
            return true;
        }
        if is_java && !is_bedrock { return m.java_fallback_state != 0; }
        if is_bedrock && !is_java { return m.bedrock_fallback_id != 0; }
        return false;
    }
    if m.content_kind == CONTENT_ITEM {
        if client_has_cap(caps, CLIENT_CAP_CUSTOM_ITEMS) {
            return true;
        }
        if is_java && !is_bedrock { return m.java_fallback_state != 0; }
        if is_bedrock && !is_java { return m.bedrock_fallback_id != 0; }
        return false;
    }
    return true;
}

// Deactivates a mapping matching `(kind, ns, key)`. Returns `true` if found and removed.
fn unregister_cross_mapping(
    tr:   CrossEditionTranslator&,
    kind: u8,
    ns:   const u8[:],
    key:  const u8[:],
) -> bool {
    let idx = find_cross_mapping(tr, kind, ns, key);
    if idx < 0 {
        return false;
    }
    tr.mappings[idx].active = false;
    return true;
}

// Returns the number of active cross-edition mappings.
fn active_cross_mapping_count(tr: CrossEditionTranslator&) -> u32 {
    var count: u32 = 0;
    for i in tr.mappings.len {
        if tr.mappings[i].active {
            count++;
        }
    }
    return count;
}
