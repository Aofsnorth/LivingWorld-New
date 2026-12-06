// Milestone 2+8: Bounded namespaced extension KV persistence store (`ext:<ns>:<key>`).
//
// Public invariants:
// - Hard DAG rule: zero imports from any other `src/` package (stdlib only).
// - Zero-heap inline storage: max 128 entries, fixed-size byte buffers.
// - Schema version tracking, dirty-flag flush accounting, and deterministic
//   big-endian length-prefixed binary encode/decode helpers.
namespace plugin;

import std;

const PERSIST_MAGIC_0: u8 = 76; // 'L'
const PERSIST_MAGIC_1: u8 = 87; // 'W'
const PERSIST_MAGIC_2: u8 = 80; // 'P'
const PERSIST_MAGIC_3: u8 = 83; // 'S'

const PERSIST_SCHEMA_VERSION:   u16 = 1;
const MAX_PERSIST_ENTRIES:      i64 = 128;
const MAX_PERSIST_NS_LEN:       i64 = 32;
const MAX_PERSIST_KEY_LEN:      i64 = 64;
const MAX_PERSIST_FULL_KEY_LEN: i64 = 104;
const MAX_PERSIST_VAL_LEN:      i64 = 128;
const MAX_PERSIST_BLOB_LEN:     i64 = 32768;

struct ExtKvEntry {
    ns:     u8[..32]  = "",
    key:    u8[..64]  = "",
    val:    u8[..128] = "",
    active: bool      = false,
    dirty:  bool      = false,
}

struct ExtKvStore {
    schema_version: u16               = PERSIST_SCHEMA_VERSION,
    entries:        ExtKvEntry[..128] = [],
    active_count:   u16               = 0,
    dirty_count:    u16               = 0,
    flush_count:    u64               = 0,
    dirty:          bool              = false,
}

fn kv_bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn kv_valid_ns(ns: const u8[:]) -> bool {
    if ns.len == 0 || ns.len > MAX_PERSIST_NS_LEN { return false; }
    for i in ns.len {
        let c = ns[i];
        let ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-';
        if !ok { return false; }
    }
    return true;
}

fn kv_valid_key(key: const u8[:]) -> bool {
    if key.len == 0 || key.len > MAX_PERSIST_KEY_LEN { return false; }
    if key[0] == '/' || key[key.len - 1] == '/' { return false; }
    for i in key.len {
        let c = key[i];
        let ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.' || c == '/';
        if !ok { return false; }
        if i + 1 < key.len && c == '.' && key[i + 1] == '.' { return false; }
    }
    return true;
}

fn kv_copy_32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < MAX_PERSIST_NS_LEN { src.len } else { MAX_PERSIST_NS_LEN };
    for i in n { dst.push(src[i]); }
}

fn kv_copy_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < MAX_PERSIST_KEY_LEN { src.len } else { MAX_PERSIST_KEY_LEN };
    for i in n { dst.push(src[i]); }
}

fn kv_copy_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < MAX_PERSIST_VAL_LEN { src.len } else { MAX_PERSIST_VAL_LEN };
    for i in n { dst.push(src[i]); }
}

fn kv_store_init(store: ExtKvStore&, schema_version: u16) {
    store.schema_version = if schema_version > 0 && schema_version <= PERSIST_SCHEMA_VERSION { schema_version } else { PERSIST_SCHEMA_VERSION };
    store.entries.clear();
    store.active_count = 0;
    store.dirty_count = 0;
    store.flush_count = 0;
    store.dirty = false;
}

// Formats canonical namespaced key `ext:<ns>:<key>` into `out`.
fn kv_format_full_key(ns: const u8[:], key: const u8[:], out: u8[..104]&) -> bool {
    out.clear();
    if !kv_valid_ns(ns) || !kv_valid_key(key) { return false; }
    if 5 + ns.len + key.len > MAX_PERSIST_FULL_KEY_LEN { return false; }
    out.push('e');
    out.push('x');
    out.push('t');
    out.push(':');
    for i in ns.len { out.push(ns[i]); }
    out.push(':');
    for i in key.len { out.push(key[i]); }
    return true;
}

fn kv_find_slot(store: ExtKvStore&, ns: const u8[:], key: const u8[:]) -> i64 {
    for i in store.entries.len {
        if store.entries[i].active && kv_bytes_eq(store.entries[i].ns, ns) && kv_bytes_eq(store.entries[i].key, key) {
            return i;
        }
    }
    return -1;
}

fn kv_put(store: ExtKvStore&, ns: const u8[:], key: const u8[:], val: const u8[:]) -> bool {
    if !kv_valid_ns(ns) || !kv_valid_key(key) || val.len > MAX_PERSIST_VAL_LEN {
        return false;
    }

    let existing = kv_find_slot(store, ns, key);
    if existing >= 0 {
        kv_copy_128(store.entries[existing].val, val);
        if !store.entries[existing].dirty {
            store.entries[existing].dirty = true;
            store.dirty_count++;
        }
        store.dirty = true;
        return true;
    }

    var free_idx: i64 = -1;
    for i in store.entries.len {
        if !store.entries[i].active {
            free_idx = i;
            break;
        }
    }

    var entry = ExtKvEntry { active: true, dirty: true };
    kv_copy_32(entry.ns, ns);
    kv_copy_64(entry.key, key);
    kv_copy_128(entry.val, val);

    if free_idx >= 0 {
        store.entries[free_idx] = entry;
    } else {
        if store.entries.len >= MAX_PERSIST_ENTRIES { return false; }
        store.entries.push(entry);
    }
    store.active_count++;
    store.dirty_count++;
    store.dirty = true;
    return true;
}

fn kv_get(store: ExtKvStore&, ns: const u8[:], key: const u8[:], out_val: u8[..128]&) -> bool {
    out_val.clear();
    let idx = kv_find_slot(store, ns, key);
    if idx < 0 { return false; }
    kv_copy_128(out_val, store.entries[idx].val);
    return true;
}

fn kv_delete(store: ExtKvStore&, ns: const u8[:], key: const u8[:]) -> bool {
    let idx = kv_find_slot(store, ns, key);
    if idx < 0 { return false; }
    if store.entries[idx].dirty && store.dirty_count > 0 {
        store.dirty_count--;
    }
    store.entries[idx].active = false;
    store.entries[idx].dirty = false;
    if store.active_count > 0 { store.active_count--; }
    store.dirty = true;
    return true;
}

fn kv_delete_namespace(store: ExtKvStore&, ns: const u8[:]) -> u16 {
    var removed: u16 = 0;
    for i in store.entries.len {
        if store.entries[i].active && kv_bytes_eq(store.entries[i].ns, ns) {
            if store.entries[i].dirty && store.dirty_count > 0 {
                store.dirty_count--;
            }
            store.entries[i].active = false;
            store.entries[i].dirty = false;
            if store.active_count > 0 { store.active_count--; }
            removed++;
        }
    }
    if removed > 0 { store.dirty = true; }
    return removed;
}

// Clears all entry and store dirty flags after a durable flush and increments `flush_count`.
fn kv_mark_flushed(store: ExtKvStore&) -> u16 {
    var flushed: u16 = 0;
    for i in store.entries.len {
        if store.entries[i].active && store.entries[i].dirty {
            store.entries[i].dirty = false;
            flushed++;
        }
    }
    store.dirty_count = 0;
    if store.dirty || flushed > 0 {
        store.dirty = false;
        store.flush_count++;
    }
    return flushed;
}

fn kv_push_u16_be(out: u8[..32768]&, v: u16) -> bool {
    if out.len + 2 > MAX_PERSIST_BLOB_LEN { return false; }
    out.push(((v >> 8) & 255) as u8);
    out.push((v & 255) as u8);
    return true;
}

fn kv_push_bytes(out: u8[..32768]&, src: const u8[:]) -> bool {
    if out.len + 2 + src.len > MAX_PERSIST_BLOB_LEN { return false; }
    if !kv_push_u16_be(out, src.len as u16) { return false; }
    for i in src.len { out.push(src[i]); }
    return true;
}

fn kv_read_u16_be(data: const u8[:], pos: i64&, out_v: u16&) -> bool {
    if pos < 0 || pos > data.len - 2 { return false; }
    let hi = data[pos] as u16;
    let lo = data[pos + 1] as u16;
    out_v = (hi << 8) | lo;
    pos += 2;
    return true;
}

// Encodes active entries in deterministic slot order:
// [4B magic "LWPS"][2B schema_version][2B count] + count * ([2B ns][2B key][2B val]).
fn kv_encode_binary(store: ExtKvStore&, out: u8[..32768]&) -> i64 {
    out.clear();
    if store.schema_version == 0 || store.schema_version > PERSIST_SCHEMA_VERSION { return -1; }
    out.push(PERSIST_MAGIC_0);
    out.push(PERSIST_MAGIC_1);
    out.push(PERSIST_MAGIC_2);
    out.push(PERSIST_MAGIC_3);
    if !kv_push_u16_be(out, store.schema_version) { return -1; }
    if !kv_push_u16_be(out, store.active_count) { return -1; }

    var written: u16 = 0;
    for i in store.entries.len {
        if !store.entries[i].active { continue; }
        if !kv_push_bytes(out, store.entries[i].ns) { out.clear(); return -1; }
        if !kv_push_bytes(out, store.entries[i].key) { out.clear(); return -1; }
        if !kv_push_bytes(out, store.entries[i].val) { out.clear(); return -1; }
        written++;
    }
    if written != store.active_count { out.clear(); return -1; }
    return out.len;
}

fn kv_decode_binary(data: const u8[:], out: ExtKvStore&) -> bool {
    kv_store_init(out, PERSIST_SCHEMA_VERSION);
    if data.len < 8 { return false; }
    if data[0] != PERSIST_MAGIC_0 || data[1] != PERSIST_MAGIC_1 || data[2] != PERSIST_MAGIC_2 || data[3] != PERSIST_MAGIC_3 {
        return false;
    }

    var pos:   i64 = 4;
    var ver:   u16 = 0;
    var count: u16 = 0;
    if !kv_read_u16_be(data, pos, ver) || !kv_read_u16_be(data, pos, count) { return false; }
    if ver == 0 || ver > PERSIST_SCHEMA_VERSION || count > MAX_PERSIST_ENTRIES {
        return false;
    }
    out.schema_version = ver;

    for _ in count as i64 {
        var ns_len: u16 = 0;
        if !kv_read_u16_be(data, pos, ns_len) { kv_store_init(out, PERSIST_SCHEMA_VERSION); return false; }
        let n_ns = ns_len as i64;
        if n_ns > MAX_PERSIST_NS_LEN || n_ns > data.len - pos { kv_store_init(out, PERSIST_SCHEMA_VERSION); return false; }
        let ns_slice = data[pos..pos + n_ns];
        pos += n_ns;

        var key_len: u16 = 0;
        if !kv_read_u16_be(data, pos, key_len) { kv_store_init(out, PERSIST_SCHEMA_VERSION); return false; }
        let n_key = key_len as i64;
        if n_key > MAX_PERSIST_KEY_LEN || n_key > data.len - pos { kv_store_init(out, PERSIST_SCHEMA_VERSION); return false; }
        let key_slice = data[pos..pos + n_key];
        pos += n_key;

        var val_len: u16 = 0;
        if !kv_read_u16_be(data, pos, val_len) { kv_store_init(out, PERSIST_SCHEMA_VERSION); return false; }
        let n_val = val_len as i64;
        if n_val > MAX_PERSIST_VAL_LEN || n_val > data.len - pos { kv_store_init(out, PERSIST_SCHEMA_VERSION); return false; }
        let val_slice = data[pos..pos + n_val];
        pos += n_val;

        if kv_find_slot(out, ns_slice, key_slice) >= 0 {
            kv_store_init(out, PERSIST_SCHEMA_VERSION);
            return false;
        }
        if !kv_put(out, ns_slice, key_slice, val_slice) {
            kv_store_init(out, PERSIST_SCHEMA_VERSION);
            return false;
        }
    }

    if pos != data.len || out.active_count != count {
        kv_store_init(out, PERSIST_SCHEMA_VERSION);
        return false;
    }
    for i in out.entries.len { out.entries[i].dirty = false; }
    out.dirty_count = 0;
    out.dirty = false;
    return true;
}
