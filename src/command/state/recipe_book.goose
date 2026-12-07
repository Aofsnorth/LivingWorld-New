// Vanilla Java 26.3 per-player Recipe Book tracking (unlock/lock, /recipe give|take).
//
// Invariants:
// - `RECIPE_BOOK_COUNT == 2042` (<= 2048 = 32 * 64), so all tracked official Java 26.3 recipes fit
//   in a fixed-capacity zero-heap bitset (`unlocked_bits: u64[32]`) masked by `recipe_word_all_mask()`.
// - Indices `0..42` preserve the original 43 canonical recipes; indices `43..2041` hold the
//   remaining 1,999 official Java 26.3 recipes in sorted lexicographical order for O(log N) lookup.
// - Lookups match case-insensitively with or without the `minecraft:` namespace prefix and return
//   -1 / `false` for unknown recipe IDs, non-`minecraft:` namespaces, or unknown players.
namespace command;

import std;
import command.parser.parser;
import command.state.advancement;
import command.data.recipe_book_a;
import command.data.recipe_book_b;

const RECIPE_BOOK_COUNT:          i64 = 2042;
const RECIPE_BOOK_WORDS:          i64 = 32;
const RECIPE_BOOK_ORIG_COUNT:     i64 = 43;
const RECIPE_BOOK_SPLIT:          i64 = 1024;
const RECIPE_MAX_TRACKED_PLAYERS: i64 = 4096;

struct PlayerRecipeBook {
    username:            u8[..32] = "",
    unlocked_bits:       u64[32]  = [0; 32],
    gui_open:            bool     = false,
    filtering_craftable: bool     = false,
    last_access_seq:     u64      = 0,
}

root struct RecipeBookStore {
    players:    PlayerRecipeBook[>..] = [],
    access_seq: u64                   = 0,
}

var g_recipe_book = RecipeBookStore {};

fn reset_recipe_book() {
    g_recipe_book.players.clear();
    g_recipe_book.access_seq = 0;
}

fn recipe_id_at(idx: i64) -> const u8[:] {
    if idx < 0 || idx >= RECIPE_BOOK_COUNT { return ""; }
    if idx < RECIPE_BOOK_SPLIT { return recipe_id_at_a(idx); }
    return recipe_id_at_b(idx);
}

fn recipe_cmp_bytes(a: const u8[:], b: const u8[:]) -> i32 {
    let n = if a.len < b.len { a.len } else { b.len };
    for i in n {
        if a[i] < b[i] { return -1; }
        if a[i] > b[i] { return 1; }
    }
    if a.len < b.len { return -1; }
    if a.len > b.len { return 1; }
    return 0;
}

fn find_recipe_index(raw_id: const u8[:]) -> i64 {
    if raw_id.len == 0 || raw_id.len > 96 { return -1; }
    let lc = lower_copy96(raw_id);
    let stripped = strip_minecraft_prefix(lc);
    if stripped.len == 0 || 10 + stripped.len > 96 { return -1; }
    for i in stripped.len {
        if stripped[i] == ':' { return -1; }
    }
    var canon: u8[..96] = "minecraft:";
    for i in stripped.len {
        canon.push(stripped[i]);
    }
    for i in RECIPE_BOOK_ORIG_COUNT {
        if recipe_id_at_a(i) == canon {
            return i;
        }
    }
    var lo: i64 = RECIPE_BOOK_ORIG_COUNT;
    var hi: i64 = RECIPE_BOOK_COUNT - 1;
    while lo <= hi {
        let mid = lo + ((hi - lo) >> 1);
        let cmp = recipe_cmp_bytes(recipe_id_at(mid), canon);
        if cmp == 0 { return mid; }
        if cmp < 0 {
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    return -1;
}

fn find_recipe_player_index(store: RecipeBookStore&, username: const u8[:]) -> i64 {
    for i in store.players.len {
        if eq_ci(store.players[i].username, username) {
            store.access_seq++;
            store.players[i].last_access_seq = store.access_seq;
            return i;
        }
    }
    return -1;
}

fn ensure_recipe_player(store: RecipeBookStore&, username: const u8[:]) -> i64 {
    let idx = find_recipe_player_index(store, username);
    if idx >= 0 { return idx; }
    store.access_seq++;
    var rec = PlayerRecipeBook {};
    rec.username = lower_copy32(username);
    rec.last_access_seq = store.access_seq;
    if store.players.len >= RECIPE_MAX_TRACKED_PLAYERS {
        // LRU eviction (VP-PF07 P1): overwrite least-recently-accessed player slot.
        var victim: i64 = 0;
        var victim_seq = store.players[0].last_access_seq;
        var i: i64 = 1;
        while i < store.players.len {
            if store.players[i].last_access_seq < victim_seq {
                victim = i;
                victim_seq = store.players[i].last_access_seq;
            }
            i++;
        }
        store.players[victim] = rec;
        return victim;
    }
    store.players.push(rec);
    return store.players.len - 1;
}

fn recipe_word_index(idx: i64) -> i64 {
    return idx >> 6;
}

fn recipe_bit_mask(idx: i64) -> u64 {
    return (1 as u64) << ((idx & 63) as u64);
}

fn recipe_word_all_mask(w: i64) -> u64 {
    let base = w * 64;
    if base >= RECIPE_BOOK_COUNT { return 0; }
    let rem = RECIPE_BOOK_COUNT - base;
    if rem >= 64 { return ~(0 as u64); }
    return ((1 as u64) << (rem as u64)) - 1;
}

fn recipe_has(store: RecipeBookStore&, username: const u8[:], recipe_id: const u8[:]) -> bool {
    let ridx = find_recipe_index(recipe_id);
    if ridx < 0 || ridx >= RECIPE_BOOK_COUNT { return false; }
    let pidx = find_recipe_player_index(store, username);
    if pidx < 0 { return false; }
    let w = recipe_word_index(ridx);
    return (store.players[pidx].unlocked_bits[w] & recipe_bit_mask(ridx)) != 0;
}

fn recipe_unlocked_count(store: RecipeBookStore&, username: const u8[:]) -> i32 {
    let pidx = find_recipe_player_index(store, username);
    if pidx < 0 { return 0; }
    var total: i32 = 0;
    for w in RECIPE_BOOK_WORDS {
        total += popcount_u64(store.players[pidx].unlocked_bits[w]);
    }
    return total;
}

fn recipe_set_single(store: RecipeBookStore&, username: const u8[:], ridx: i64, unlocking: bool) -> i32 {
    if ridx < 0 || ridx >= RECIPE_BOOK_COUNT { return 0; }
    let pidx = ensure_recipe_player(store, username);
    let w = recipe_word_index(ridx);
    let bit = recipe_bit_mask(ridx);
    let prev = store.players[pidx].unlocked_bits[w];
    let next = if unlocking { prev | bit } else { prev & (~bit) };
    store.players[pidx].unlocked_bits[w] = next;
    return if prev != next { 1 } else { 0 };
}

fn recipe_apply_all(store: RecipeBookStore&, username: const u8[:], unlocking: bool) -> i32 {
    let pidx = ensure_recipe_player(store, username);
    var changed: i32 = 0;
    for w in RECIPE_BOOK_WORDS {
        let mask = recipe_word_all_mask(w);
        let prev = store.players[pidx].unlocked_bits[w];
        let next = if unlocking { prev | mask } else { prev & (~mask) };
        store.players[pidx].unlocked_bits[w] = next;
        changed += popcount_u64(prev ^ next);
    }
    return changed;
}

fn unlock_recipe(store: RecipeBookStore&, username: const u8[:], recipe_id: const u8[:]) -> i32 {
    let ridx = find_recipe_index(recipe_id);
    if ridx < 0 { return 0; }
    return recipe_set_single(store, username, ridx, true);
}

fn lock_recipe(store: RecipeBookStore&, username: const u8[:], recipe_id: const u8[:]) -> i32 {
    let ridx = find_recipe_index(recipe_id);
    if ridx < 0 { return 0; }
    return recipe_set_single(store, username, ridx, false);
}

fn unlock_all_recipes(store: RecipeBookStore&, username: const u8[:]) -> i32 {
    return recipe_apply_all(store, username, true);
}

fn lock_all_recipes(store: RecipeBookStore&, username: const u8[:]) -> i32 {
    return recipe_apply_all(store, username, false);
}
