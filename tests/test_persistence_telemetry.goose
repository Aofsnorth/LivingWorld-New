// Wave 7 persistence & telemetry unit tests (W7-01).
import std;
import lw from "../src";
import lw.plugin.persistence;
import lw.plugin.telemetry;

fn bytes_contains(hay: const u8[:], needle: const u8[:]) -> bool {
    if (needle.len == 0) {
        return true;
    }
    if (needle.len > hay.len) {
        return false;
    }
    let limit = hay.len - needle.len;
    var i: i64 = 0;
    while (i <= limit) {
        var matched = true;
        var j: i64 = 0;
        while (j < needle.len) {
            if (hay[i + j] != needle[j]) {
                matched = false;
                break;
            }
            j += 1;
        }
        if (matched) {
            return true;
        }
        i += 1;
    }
    return false;
}

fn test_kv_key_validation() {
    var out: u8[..104] = "";
    assert(plugin::kv_format_full_key("my_ext-1", "player/score.v1", out));
    assert(out == "ext:my_ext-1:player/score.v1");

    assert(!plugin::kv_format_full_key("ns1", "../secret", out));
    assert(!plugin::kv_format_full_key("ns1", "a/../b", out));
    assert(!plugin::kv_format_full_key("ns1", "..", out));
    assert(!plugin::kv_format_full_key("ns1", "/leading", out));
    assert(!plugin::kv_format_full_key("ns1", "trailing/", out));
    assert(!plugin::kv_format_full_key("BadNS", "ok", out));
    assert(!plugin::kv_format_full_key("", "ok", out));
    assert(!plugin::kv_format_full_key("ns1", "BadKey", out));
    assert(!plugin::kv_format_full_key("ns1", "a b", out));
    assert(!plugin::kv_format_full_key("ns1", "", out));
}

fn test_kv_crud_and_flush() {
    var store = plugin::ExtKvStore {};
    plugin::kv_store_init(store, plugin::PERSIST_SCHEMA_VERSION);

    assert(plugin::kv_put(store, "ns_a", "k1", "v1"));
    assert(plugin::kv_put(store, "ns_a", "k2", "v2"));
    assert(plugin::kv_put(store, "ns_b", "k1", "vb"));
    assert(store.active_count == 3);
    assert(store.dirty_count == 3);
    assert(store.dirty);

    var val: u8[..128] = "";
    assert(plugin::kv_get(store, "ns_a", "k1", val));
    assert(val == "v1");
    assert(!plugin::kv_get(store, "ns_a", "missing", val));

    assert(plugin::kv_put(store, "ns_a", "k1", "v1_updated"));
    assert(store.active_count == 3);
    assert(plugin::kv_get(store, "ns_a", "k1", val));
    assert(val == "v1_updated");

    let flushed = plugin::kv_mark_flushed(store);
    assert(flushed == 3);
    assert(store.dirty_count == 0 && !store.dirty);
    assert(store.flush_count == 1);

    assert(plugin::kv_delete(store, "ns_a", "k1"));
    assert(!plugin::kv_delete(store, "ns_a", "k1"));
    assert(store.active_count == 2 && store.dirty);
    assert(!plugin::kv_get(store, "ns_a", "k1", val));

    let removed = plugin::kv_delete_namespace(store, "ns_a");
    assert(removed == 1);
    assert(store.active_count == 1);
    assert(plugin::kv_get(store, "ns_b", "k1", val));
    assert(val == "vb");
}

fn test_kv_binary_roundtrip_and_corrupt() {
    var store = plugin::ExtKvStore {};
    plugin::kv_store_init(store, plugin::PERSIST_SCHEMA_VERSION);
    assert(plugin::kv_put(store, "econ", "bank/alice", "1250"));
    assert(plugin::kv_put(store, "quest", "stage.1", "done"));

    var blob: u8[..32768] = "";
    let n = plugin::kv_encode_binary(store, blob);
    assert(n > 8 && n == blob.len);
    assert(blob[0] == plugin::PERSIST_MAGIC_0 && blob[1] == plugin::PERSIST_MAGIC_1);
    assert(blob[2] == plugin::PERSIST_MAGIC_2 && blob[3] == plugin::PERSIST_MAGIC_3);

    var decoded = plugin::ExtKvStore {};
    assert(plugin::kv_decode_binary(blob, decoded));
    assert(decoded.active_count == 2);
    assert(decoded.dirty_count == 0 && !decoded.dirty);

    var val: u8[..128] = "";
    assert(plugin::kv_get(decoded, "econ", "bank/alice", val) && val == "1250");
    assert(plugin::kv_get(decoded, "quest", "stage.1", val) && val == "done");

    var bad_magic: u8[..32768] = "";
    var i:         i64         = 0;
    while (i < blob.len) {
        bad_magic.push(blob[i]);
        i += 1;
    }
    bad_magic[0] = 0;
    assert(!plugin::kv_decode_binary(bad_magic, decoded));

    var bad_ver: u8[..32768] = "";
    i = 0;
    while (i < blob.len) {
        bad_ver.push(blob[i]);
        i += 1;
    }
    bad_ver[5] = 99;
    assert(!plugin::kv_decode_binary(bad_ver, decoded));

    var truncated: u8[..32768] = "";
    i = 0;
    while (i < blob.len - 2) {
        truncated.push(blob[i]);
        i += 1;
    }
    assert(!plugin::kv_decode_binary(truncated, decoded));

    var trailing: u8[..32768] = "";
    i = 0;
    while (i < blob.len) {
        trailing.push(blob[i]);
        i += 1;
    }
    trailing.push(0);
    assert(!plugin::kv_decode_binary(trailing, decoded));

    var tiny: u8[..8] = "";
    tiny.push(76);
    tiny.push(87);
    tiny.push(80);
    tiny.push(83);
    assert(!plugin::kv_decode_binary(tiny, decoded));
}

fn test_telemetry_ring_and_overruns() {
    var store = plugin::ExtensionTelemetryStore {};
    assert(store.tick_budget_us == plugin::TELEMETRY_TICK_BUDGET_US);

    var idx: i32 = -1;
    var i:   i64 = 0;
    while (i < 32) {
        idx = plugin::telemetry_record_tick(store, "fast_ext", 1000);
        i += 1;
    }
    assert(idx >= 0);
    assert(plugin::telemetry_ring_avg_us(store.entries[idx]) == 1000);
    assert(plugin::telemetry_ring_min_us(store.entries[idx]) == 1000);
    assert(plugin::telemetry_ring_max_us(store.entries[idx]) == 1000);
    assert(store.entries[idx].overrun_count == 0);

    let _ = plugin::telemetry_record_tick(store, "fast_ext", 1320);
    assert(plugin::telemetry_ring_avg_us(store.entries[idx]) == 1010);
    assert(plugin::telemetry_ring_min_us(store.entries[idx]) == 1000);
    assert(plugin::telemetry_ring_max_us(store.entries[idx]) == 1320);

    i = 0;
    while (i < 32) {
        let _ = plugin::telemetry_record_tick(store, "fast_ext", 500);
        i += 1;
    }
    assert(plugin::telemetry_ring_avg_us(store.entries[idx]) == 500);
    assert(plugin::telemetry_ring_min_us(store.entries[idx]) == 500);
    assert(plugin::telemetry_ring_max_us(store.entries[idx]) == 500);

    let sidx = plugin::telemetry_record_tick(store, "streak_ext", 2500);
    let _ = plugin::telemetry_record_tick(store, "streak_ext", 2600);
    assert(store.entries[sidx].overrun_count == 2 && store.entries[sidx].consecutive_overruns == 2);

    let _ = plugin::telemetry_record_tick(store, "streak_ext", 1500);
    assert(store.entries[sidx].consecutive_overruns == 0);

    let _ = plugin::telemetry_record_tick(store, "streak_ext", 2100);
    let _ = plugin::telemetry_record_tick(store, "streak_ext", 2200);
    let _ = plugin::telemetry_record_tick(store, "streak_ext", 2300);
    assert(store.entries[sidx].consecutive_overruns == 3);
    assert(store.entries[sidx].overrun_count == 5);
    assert(plugin::telemetry_is_offender(store, sidx));
}

fn test_telemetry_ipc_cb_offenders_and_format() {
    var store = plugin::ExtensionTelemetryStore {};
    let h_idx = plugin::telemetry_record_tick(store, "healthy", 400);
    assert(plugin::telemetry_record_ipc(store, "healthy", false));
    assert(plugin::telemetry_record_ipc(store, "healthy", false));
    assert(!plugin::telemetry_is_offender(store, h_idx));

    let cb_idx = plugin::telemetry_record_tick(store, "cb_ext", 500);
    assert(plugin::telemetry_record_ipc(store, "cb_ext", true));
    assert(plugin::telemetry_record_ipc(store, "cb_ext", true));
    assert(plugin::telemetry_record_cb_trip(store, "cb_ext", true));
    assert(store.total_ipc_drops == 2 && store.total_cb_trips == 1);
    assert(plugin::telemetry_is_offender(store, cb_idx));

    let slow_idx = plugin::telemetry_record_tick(store, "avg_slow", 3500);
    assert(plugin::telemetry_is_offender(store, slow_idx));
    assert(plugin::telemetry_count_offenders(store) == 2);
    assert(plugin::telemetry_find_worst_offender(store) == slow_idx);

    var line: u8[..256] = "";
    assert(plugin::telemetry_format_extension(store, cb_idx, line));
    assert(bytes_contains(line, "cb_ext"));
    assert(bytes_contains(line, "drop=2") && bytes_contains(line, "cb=1"));
    assert(bytes_contains(line, "[SLOW]"));

    assert(plugin::telemetry_format_extension(store, h_idx, line));
    assert(bytes_contains(line, "healthy") && !bytes_contains(line, "[SLOW]"));

    var summary: u8[..1024] = "";
    assert(plugin::telemetry_format_summary(store, summary));
    assert(bytes_contains(summary, "exts=3") && bytes_contains(summary, "budget=2000us"));
    assert(bytes_contains(summary, "offenders=2") && bytes_contains(summary, "drops=2"));

    assert(plugin::telemetry_reset_extension(store, "cb_ext"));
    assert(!store.entries[cb_idx].cb_open && plugin::telemetry_count_offenders(store) == 1);
}

fn main() {
    test_kv_key_validation();
    test_kv_crud_and_flush();
    test_kv_binary_roundtrip_and_corrupt();
    test_telemetry_ring_and_overruns();
    test_telemetry_ipc_cb_offenders_and_format();
    print("[PASS] test_persistence_telemetry");
}
