// LivingWorld Native Extension Reference Example: `example.hello`
// Demonstrates zero-heap manifest metadata, lifecycle hooks, player-join event
// callback, and `ext:hello:visits` persistence integration.
import std;

const HELLO_EXT_ID:      const u8[:] = "example.hello";
const HELLO_EXT_NAME:    const u8[:] = "Native Hello Extension";
const HELLO_EXT_VERSION: const u8[:] = "1.0.0";
const HELLO_API_VERSION: const u8[:] = "1.0";
const HELLO_PERSIST_KEY: const u8[:] = "ext:hello:visits";

// Capability bitmask: CAP_COMMANDS (1) | CAP_EVENTS (2) | CAP_SCHEDULER (1024).
const HELLO_CAP_MASK:    u32 = 1027;
const HELLO_MAX_PLAYERS: i64 = 64;

struct HelloVisitEntry {
    player_name: u8[..32] = "",
    visits:      u64      = 0,
    active:      bool     = false,
}

struct HelloExtState {
    loaded:       bool                  = false,
    enabled:      bool                  = false,
    tick_count:   u64                   = 0,
    total_visits: u64                   = 0,
    players:      HelloVisitEntry[..64] = [],
}

fn hello_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

// ==================== Lifecycle Hooks ====================

fn hello_on_load(state: HelloExtState&) -> bool {
    state.loaded = true;
    state.enabled = false;
    return true;
}

fn hello_on_enable(state: HelloExtState&) -> bool {
    if !state.loaded { return false; }
    state.enabled = true;
    return true;
}

fn hello_on_tick(state: HelloExtState&, tick_index: u64) {
    if !state.enabled { return; }
    state.tick_count = tick_index;
}

fn hello_on_disable(state: HelloExtState&) -> bool {
    state.enabled = false;
    return true;
}

// ==================== Persistence (`ext:hello:visits`) ====================

fn hello_load_visits(state: HelloExtState&, key: const u8[:], stored_visits: u64) -> bool {
    if !hello_eq(key, HELLO_PERSIST_KEY) { return false; }
    state.total_visits = stored_visits;
    return true;
}

fn hello_save_visits(state: HelloExtState&, out_key: u8[..32]&, out_visits: u64&) -> bool {
    out_key.clear();
    for i in HELLO_PERSIST_KEY.len { out_key.push(HELLO_PERSIST_KEY[i]); }
    out_visits = state.total_visits;
    return true;
}

// ==================== Event Callback ====================

fn hello_on_player_join(state: HelloExtState&, player_name: const u8[:]) -> u64 {
    if !state.enabled || player_name.len == 0 || player_name.len > 32 { return 0; }
    state.total_visits = state.total_visits + 1;
    for i in state.players.len {
        if state.players[i].active && hello_eq(state.players[i].player_name, player_name) {
            state.players[i].visits = state.players[i].visits + 1;
            return state.players[i].visits;
        }
    }
    if state.players.len < HELLO_MAX_PLAYERS {
        var rec = HelloVisitEntry { visits: 1, active: true };
        for i in player_name.len { rec.player_name.push(player_name[i]); }
        state.players.push(rec);
        return 1;
    }
    return state.total_visits;
}

fn main() {
    var ext = HelloExtState {};
    hello_on_load(ext);
    hello_load_visits(ext, HELLO_PERSIST_KEY, 5);
    hello_on_enable(ext);
    hello_on_tick(ext, 1);
    let _ = hello_on_player_join(ext, "Steve");
    var key_buf: u8[..32] = "";
    var saved:   u64      = 0;
    hello_save_visits(ext, key_buf, saved);
    hello_on_disable(ext);
}
