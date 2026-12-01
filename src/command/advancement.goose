// Vanilla Java 26.3 per-player Advancement state tracking (128-bit bitmask across all 5 tabs),
// parent/child DAG traversal (only/from/through/until/everything), pending toast queue, and gameplay triggers.
namespace command;

import std;
import world.world;
import command.parser;
import command.advancement_data;

struct PlayerAdvancements {
    username:      u8[..32] = "",
    mask_lo:       u64      = 0,
    mask_hi:       u64      = 0,
    pending_lo:    u64      = 0,
    pending_hi:    u64      = 0,
    trigger_count: i32      = 0,
}

root struct AdvancementStore {
    players:         PlayerAdvancements[>..] = [],
    pending_players: i32                     = 0,
}

var g_advancements = AdvancementStore {};

fn reset_advancements() {
    g_advancements.players.clear();
    g_advancements.pending_players = 0;
}

fn has_pending_notifications(store: AdvancementStore&) -> bool {
    return store.pending_players > 0;
}

fn find_advancement_index(raw_id: const u8[:]) -> i64 {
    let lc = lower_copy96(raw_id);
    let stripped = strip_minecraft_prefix(lc);
    for i in ADV_COUNT {
        let sp = advancement_spec_at(i);
        if sp.id == lc || strip_minecraft_prefix(sp.id) == stripped {
            return i;
        }
    }
    return -1;
}

fn find_adv_player_index(store: AdvancementStore&, username: const u8[:]) -> i64 {
    for i in store.players.len {
        if eq_ci(store.players[i].username, username) { return i; }
    }
    return -1;
}

fn ensure_adv_player(store: AdvancementStore&, username: const u8[:]) -> i64 {
    let idx = find_adv_player_index(store, username);
    if idx >= 0 { return idx; }
    var rec = PlayerAdvancements {};
    rec.username = lower_copy32(username);
    store.players.push(rec);
    return store.players.len - 1;
}

fn popcount_u64(mask: u64) -> i32 {
    var m = mask;
    var c: i32 = 0;
    while m != 0 {
        m = m & (m - 1);
        c++;
    }
    return c;
}

fn adv_bit_at(idx: i64) -> u64, u64 {
    if idx < 0 || idx >= ADV_COUNT { return 0, 0; }
    if idx < 64 {
        return (1 as u64) << (idx as u64), 0;
    }
    return 0, (1 as u64) << ((idx - 64) as u64);
}

fn adv_has_bit(lo: u64, hi: u64, idx: i64) -> bool {
    let blo, bhi = adv_bit_at(idx);
    return (lo & blo) != 0 || (hi & bhi) != 0;
}

fn adv_all_masks() -> u64, u64 {
    if ADV_COUNT <= 0 { return 0, 0; }
    if ADV_COUNT < 64 {
        return ((1 as u64) << (ADV_COUNT as u64)) - 1, 0;
    }
    let lo = ~(0 as u64);
    if ADV_COUNT >= 128 {
        return lo, ~(0 as u64);
    }
    let hi = ((1 as u64) << ((ADV_COUNT - 64) as u64)) - 1;
    return lo, hi;
}

fn adv_popcount(lo: u64, hi: u64) -> i32 {
    return popcount_u64(lo) + popcount_u64(hi);
}

fn adv_get_masks(store: AdvancementStore&, username: const u8[:]) -> u64, u64 {
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0, 0; }
    return store.players[pidx].mask_lo, store.players[pidx].mask_hi;
}

fn adv_set_masks(store: AdvancementStore&, username: const u8[:], lo: u64, hi: u64) {
    let pidx = ensure_adv_player(store, username);
    let all_lo, all_hi = adv_all_masks();
    store.players[pidx].mask_lo = lo & all_lo;
    store.players[pidx].mask_hi = hi & all_hi;
}

fn adv_take_pending(store: AdvancementStore&, username: const u8[:]) -> u64, u64 {
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0, 0; }
    let plo = store.players[pidx].pending_lo;
    let phi = store.players[pidx].pending_hi;
    if plo != 0 || phi != 0 {
        store.players[pidx].pending_lo = 0;
        store.players[pidx].pending_hi = 0;
        if store.pending_players > 0 { store.pending_players--; }
    }
    return plo, phi;
}

fn adv_has(store: AdvancementStore&, username: const u8[:], adv_id: const u8[:]) -> bool {
    let aidx = find_advancement_index(adv_id);
    if aidx < 0 { return false; }
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return false; }
    return adv_has_bit(store.players[pidx].mask_lo, store.players[pidx].mask_hi, aidx);
}

fn adv_completed_count(store: AdvancementStore&, username: const u8[:]) -> i32 {
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0; }
    return adv_popcount(store.players[pidx].mask_lo, store.players[pidx].mask_hi);
}

fn adv_xp_reward_for_masks(lo: u64, hi: u64) -> i32 {
    var total: i32 = 0;
    for i in ADV_COUNT {
        if adv_has_bit(lo, hi, i) {
            total += advancement_spec_at(i).xp_reward;
        }
    }
    return total;
}

fn adv_ancestors_masks(idx: i64) -> u64, u64 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    var cur = idx;
    var steps: i32 = 0;
    while cur >= 0 && cur < ADV_COUNT && steps < 64 {
        let blo, bhi = adv_bit_at(cur);
        lo = lo | blo;
        hi = hi | bhi;
        cur = advancement_spec_at(cur).parent_id;
        steps++;
    }
    return lo, hi;
}

fn adv_descendants_masks(idx: i64) -> u64, u64 {
    var lo, hi = adv_bit_at(idx);
    var changed = true;
    while changed {
        changed = false;
        for i in ADV_COUNT {
            if adv_has_bit(lo, hi, i) { continue; }
            let par = advancement_spec_at(i).parent_id;
            if par >= 0 && adv_has_bit(lo, hi, par) {
                let blo, bhi = adv_bit_at(i);
                lo = lo | blo;
                hi = hi | bhi;
                changed = true;
            }
        }
    }
    return lo, hi;
}

// Compute 128-bit mask for vanilla /advancement mode: "everything", "only", "from", "until", "through".
fn adv_mode_masks(mode: const u8[:], adv_idx: i64) -> u64, u64, bool {
    if mode == "everything" {
        let alo, ahi = adv_all_masks();
        return alo, ahi, true;
    }
    if adv_idx < 0 || adv_idx >= ADV_COUNT { return 0, 0, false; }
    if mode == "only" {
        let blo, bhi = adv_bit_at(adv_idx);
        return blo, bhi, true;
    }
    if mode == "from" {
        let dlo, dhi = adv_descendants_masks(adv_idx);
        return dlo, dhi, true;
    }
    if mode == "until" {
        let alo, ahi = adv_ancestors_masks(adv_idx);
        return alo, ahi, true;
    }
    if mode == "through" {
        let alo, ahi = adv_ancestors_masks(adv_idx);
        let dlo, dhi = adv_descendants_masks(adv_idx);
        return alo | dlo, ahi | dhi, true;
    }
    return 0, 0, false;
}

// Grant or revoke a 128-bit mask of advancements for one player; queues newly granted bits in pending.
fn adv_apply_masks(store: AdvancementStore&, username: const u8[:], lo: u64, hi: u64, granting: bool) -> i32 {
    let pidx = ensure_adv_player(store, username);
    let prev_lo = store.players[pidx].mask_lo;
    let prev_hi = store.players[pidx].mask_hi;
    let next_lo = if granting { prev_lo | lo } else { prev_lo & (~lo) };
    let next_hi = if granting { prev_hi | hi } else { prev_hi & (~hi) };
    let diff_lo = prev_lo ^ next_lo;
    let diff_hi = prev_hi ^ next_hi;
    store.players[pidx].mask_lo = next_lo;
    store.players[pidx].mask_hi = next_hi;
    let had_pending = store.players[pidx].pending_lo != 0 || store.players[pidx].pending_hi != 0;
    if granting {
        store.players[pidx].pending_lo = store.players[pidx].pending_lo | diff_lo;
        store.players[pidx].pending_hi = store.players[pidx].pending_hi | diff_hi;
    } else {
        store.players[pidx].pending_lo = store.players[pidx].pending_lo & (~diff_lo);
        store.players[pidx].pending_hi = store.players[pidx].pending_hi & (~diff_hi);
    }
    let now_pending = store.players[pidx].pending_lo != 0 || store.players[pidx].pending_hi != 0;
    if !had_pending && now_pending {
        store.pending_players++;
    } else if had_pending && !now_pending && store.pending_players > 0 {
        store.pending_players--;
    }
    return adv_popcount(diff_lo, diff_hi);
}

fn adv_or_bit(lo: u64&, hi: u64&, idx: i64) {
    let blo, bhi = adv_bit_at(idx);
    lo = lo | blo;
    hi = hi | bhi;
}

fn adv_commit_trigger(store: AdvancementStore&, username: const u8[:], lo: u64, hi: u64) -> i32 {
    if lo == 0 && hi == 0 { return 0; }
    let pidx = ensure_adv_player(store, username);
    store.players[pidx].trigger_count++;
    return adv_apply_masks(store, username, lo, hi, true);
}

// Generic single-advancement trigger by canonical ID.
fn trigger_grant_id(store: AdvancementStore&, username: const u8[:], adv_id: const u8[:]) -> i32 {
    let idx = find_advancement_index(adv_id);
    if idx < 0 { return 0; }
    let lo, hi = adv_bit_at(idx);
    return adv_commit_trigger(store, username, lo, hi);
}

// =============================================================================
// Backward-Compatible 64-bit Bridge for cmd_player_meta (carries full 128-bit mask)
// =============================================================================

var g_last_mode_lo:    u64  = 0;
var g_last_mode_hi:    u64  = 0;
var g_last_mode_valid: bool = false;

fn adv_mode_mask(mode: const u8[:], adv_idx: i64) -> u64, bool {
    let lo, hi, ok = adv_mode_masks(mode, adv_idx);
    if !ok {
        g_last_mode_valid = false;
        return 0, false;
    }
    g_last_mode_lo = lo;
    g_last_mode_hi = hi;
    g_last_mode_valid = true;
    return lo, true;
}

fn adv_apply_mask(store: AdvancementStore&, username: const u8[:], mask: u64, granting: bool) -> i32 {
    let hi: u64 = if g_last_mode_valid && mask == g_last_mode_lo { g_last_mode_hi } else { 0 };
    return adv_apply_masks(store, username, mask, hi, granting);
}

// =============================================================================
// Vanilla Java 26.3 Per-Player Statistics Tracking (zero-heap-alloc)
// =============================================================================

struct StatEntry {
    username: u8[..32] = "",
    category: u8[..24] = "",
    stat_id:  u8[..64] = "",
    value:    i64      = 0,
}

root struct StatStore {
    entries: StatEntry[>..] = [],
}

var g_stats = StatStore {};

fn reset_stats() {
    g_stats.entries.clear();
}

fn copy_stat_24(dst: u8[..24]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 24 { src.len } else { 24 };
    for i in n { dst.push(src[i]); }
}

fn copy_stat_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len < 64 { src.len } else { 64 };
    for i in n { dst.push(src[i]); }
}

fn stat_find(store: StatStore&, username: const u8[:], raw_cat: const u8[:], raw_id: const u8[:]) -> i64 {
    let cat_lc = lower_copy96(raw_cat);
    let cat = strip_minecraft_prefix(cat_lc);
    let id_lc = lower_copy96(raw_id);
    let sid = strip_minecraft_prefix(id_lc);
    for i in store.entries.len {
        if eq_ci(store.entries[i].username, username)
            && store.entries[i].category == cat
            && store.entries[i].stat_id == sid
        {
            return i;
        }
    }
    return -1;
}

fn stat_get(store: StatStore&, username: const u8[:], raw_cat: const u8[:], raw_id: const u8[:]) -> i64 {
    let idx = stat_find(store, username, raw_cat, raw_id);
    if idx < 0 { return 0; }
    return store.entries[idx].value;
}

fn stat_set(store: StatStore&, username: const u8[:], raw_cat: const u8[:], raw_id: const u8[:], val: i64) {
    let idx = stat_find(store, username, raw_cat, raw_id);
    if idx >= 0 {
        store.entries[idx].value = val;
        return;
    }
    let cat_lc = lower_copy96(raw_cat);
    let cat = strip_minecraft_prefix(cat_lc);
    let id_lc = lower_copy96(raw_id);
    let sid = strip_minecraft_prefix(id_lc);
    var rec = StatEntry {};
    rec.username = lower_copy32(username);
    copy_stat_24(rec.category, cat);
    copy_stat_64(rec.stat_id, sid);
    rec.value = val;
    store.entries.push(rec);
}

fn stat_add(store: StatStore&, username: const u8[:], raw_cat: const u8[:], raw_id: const u8[:], delta: i64) {
    let cur = stat_get(store, username, raw_cat, raw_id);
    stat_set(store, username, raw_cat, raw_id, cur + delta);
}

// Comprehensive gameplay triggers (deterministic, zero-heap).
fn trigger_inventory_changed(store: AdvancementStore&, username: const u8[:], raw_item: const u8[:]) -> i32 {
    let lc = lower_copy96(raw_item);
    let item_name = strip_minecraft_prefix(lc);
    var lo: u64 = 0;
    var hi: u64 = 0;

    // Story tab triggers
    if item_name == "crafting_table" || item_name == "oak_log" || item_name == "spruce_log"
        || item_name == "birch_log" || item_name == "jungle_log" || item_name == "acacia_log"
        || item_name == "dark_oak_log" || item_name == "mangrove_log" || item_name == "cherry_log"
    {
        adv_or_bit(lo, hi, 0); // story/root
    }
    if item_name == "cobblestone" || item_name == "cobbled_deepslate" || item_name == "blackstone" {
        adv_or_bit(lo, hi, 0); // story/root
        adv_or_bit(lo, hi, 1); // story/mine_stone
    }
    if item_name == "stone_pickaxe" {
        adv_or_bit(lo, hi, 2); // story/upgrade_tools
    }
    if item_name == "iron_ingot" {
        adv_or_bit(lo, hi, 3); // story/smelt_iron
    }
    if item_name == "iron_helmet" || item_name == "iron_chestplate"
        || item_name == "iron_leggings" || item_name == "iron_boots"
    {
        adv_or_bit(lo, hi, 4); // story/obtain_armor
    }
    if item_name == "lava_bucket" {
        adv_or_bit(lo, hi, 5); // story/lava_bucket
    }
    if item_name == "iron_pickaxe" {
        adv_or_bit(lo, hi, 6); // story/iron_tools
    }
    if item_name == "obsidian" {
        adv_or_bit(lo, hi, 8); // story/form_obsidian
    }
    if item_name == "diamond" {
        adv_or_bit(lo, hi, 9); // story/mine_diamond
    }
    if item_name == "diamond_helmet" || item_name == "diamond_chestplate"
        || item_name == "diamond_leggings" || item_name == "diamond_boots"
    {
        adv_or_bit(lo, hi, 11); // story/shiny_gear
    }

    // Nether tab triggers
    if item_name == "ancient_debris" {
        adv_or_bit(lo, hi, 19); // nether/obtain_ancient_debris
    }
    if item_name == "crying_obsidian" {
        adv_or_bit(lo, hi, 22); // nether/obtain_crying_obsidian
    }
    if item_name == "netherite_helmet" || item_name == "netherite_chestplate"
        || item_name == "netherite_leggings" || item_name == "netherite_boots"
    {
        adv_or_bit(lo, hi, 27); // nether/netherite_armor
    }
    if item_name == "wither_skeleton_skull" {
        adv_or_bit(lo, hi, 28); // nether/get_wither_skull
    }
    if item_name == "blaze_rod" {
        adv_or_bit(lo, hi, 29); // nether/obtain_blaze_rod
    }
    if item_name == "potion" || item_name == "splash_potion" || item_name == "lingering_potion" {
        adv_or_bit(lo, hi, 34); // nether/brew_potion
    }

    // End tab triggers
    if item_name == "dragon_egg" {
        adv_or_bit(lo, hi, 41); // end/dragon_egg
    }
    if item_name == "dragon_breath" {
        adv_or_bit(lo, hi, 44); // end/dragon_breath
    }
    if item_name == "elytra" {
        adv_or_bit(lo, hi, 46); // end/elytra
    }

    // Adventure tab triggers
    if item_name == "armadillo_scute" {
        adv_or_bit(lo, hi, 48); // adventure/root
        adv_or_bit(lo, hi, 91); // adventure/brush_armadillo
    }

    // Husbandry tab triggers
    if item_name == "honey_bottle" {
        adv_or_bit(lo, hi, 95); // husbandry/root
        adv_or_bit(lo, hi, 96); // husbandry/safely_harvest_honey
    }
    if item_name == "tadpole_bucket" {
        adv_or_bit(lo, hi, 95);  // husbandry/root
        adv_or_bit(lo, hi, 104); // husbandry/tadpole_in_a_bucket
    }
    if item_name == "sniffer_egg" {
        adv_or_bit(lo, hi, 95);  // husbandry/root
        adv_or_bit(lo, hi, 105); // husbandry/obtain_sniffer_egg
    }
    if item_name == "cod_bucket" || item_name == "salmon_bucket"
        || item_name == "pufferfish_bucket" || item_name == "tropical_fish_bucket"
    {
        adv_or_bit(lo, hi, 95);  // husbandry/root
        adv_or_bit(lo, hi, 113); // husbandry/tactical_fishing
    }
    if item_name == "netherite_hoe" {
        adv_or_bit(lo, hi, 95);  // husbandry/root
        adv_or_bit(lo, hi, 117); // husbandry/obtain_netherite_hoe
    }
    if item_name == "axolotl_bucket" {
        adv_or_bit(lo, hi, 95);  // husbandry/root
        adv_or_bit(lo, hi, 120); // husbandry/axolotl_in_a_bucket
    }

    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_dimension_changed(store: AdvancementStore&, username: const u8[:], dim: i32) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    if dim == world::DIM_NETHER {
        adv_or_bit(lo, hi, 10); // story/enter_the_nether
        adv_or_bit(lo, hi, 16); // nether/root
    } else if dim == world::DIM_END {
        adv_or_bit(lo, hi, 15); // story/enter_the_end
        adv_or_bit(lo, hi, 39); // end/root
    }
    return adv_commit_trigger(store, username, lo, hi);
}

fn is_hostile_mob_name(mob_name: const u8[:]) -> bool {
    return mob_name == "zombie" || mob_name == "skeleton" || mob_name == "creeper"
        || mob_name == "spider" || mob_name == "cave_spider" || mob_name == "enderman"
        || mob_name == "witch" || mob_name == "slime" || mob_name == "magma_cube"
        || mob_name == "blaze" || mob_name == "wither_skeleton" || mob_name == "piglin_brute"
        || mob_name == "pillager" || mob_name == "vindicator" || mob_name == "evoker"
        || mob_name == "ravager" || mob_name == "phantom" || mob_name == "drowned"
        || mob_name == "husk" || mob_name == "stray" || mob_name == "bogged"
        || mob_name == "hoglin" || mob_name == "zoglin" || mob_name == "shulker"
        || mob_name == "guardian" || mob_name == "elder_guardian" || mob_name == "silverfish"
        || mob_name == "endermite" || mob_name == "vex" || mob_name == "warden"
        || mob_name == "wither";
}

fn trigger_entity_killed(store: AdvancementStore&, username: const u8[:], raw_mob: const u8[:]) -> i32 {
    let lc = lower_copy96(raw_mob);
    let mob_name = strip_minecraft_prefix(lc);
    var lo: u64 = 0;
    var hi: u64 = 0;
    if mob_name == "ender_dragon" {
        adv_or_bit(lo, hi, 40); // end/kill_dragon
    } else if mob_name == "ghast" {
        adv_or_bit(lo, hi, 17); // nether/return_to_sender
    } else if mob_name == "breeze" {
        adv_or_bit(lo, hi, 48); // adventure/root
        adv_or_bit(lo, hi, 51); // adventure/kill_a_mob
        adv_or_bit(lo, hi, 84); // adventure/blowback
    } else if is_hostile_mob_name(mob_name) {
        adv_or_bit(lo, hi, 48); // adventure/root
        adv_or_bit(lo, hi, 51); // adventure/kill_a_mob
    }
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_enchant_item(store: AdvancementStore&, username: const u8[:]) -> i32 {
    let lo, hi = adv_bit_at(12); // story/enchant_item
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_deflect_arrow(store: AdvancementStore&, username: const u8[:]) -> i32 {
    let lo, hi = adv_bit_at(7); // story/deflect_arrow
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_brew_potion(store: AdvancementStore&, username: const u8[:]) -> i32 {
    let lo, hi = adv_bit_at(34); // nether/brew_potion
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_summon_wither(store: AdvancementStore&, username: const u8[:]) -> i32 {
    let lo, hi = adv_bit_at(33); // nether/summon_wither
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_create_beacon(store: AdvancementStore&, username: const u8[:], full_power: bool) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 35); // nether/create_beacon
    if full_power {
        adv_or_bit(lo, hi, 37); // nether/create_full_beacon
    }
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_sleep_in_bed(store: AdvancementStore&, username: const u8[:]) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 48); // adventure/root
    adv_or_bit(lo, hi, 61); // adventure/sleep_in_bed
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_villager_trade(store: AdvancementStore&, username: const u8[:]) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 48); // adventure/root
    adv_or_bit(lo, hi, 53); // adventure/trade
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_shoot_projectile(store: AdvancementStore&, username: const u8[:], is_crossbow: bool) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 48); // adventure/root
    if is_crossbow {
        adv_or_bit(lo, hi, 56); // adventure/ol_betsy
    } else {
        adv_or_bit(lo, hi, 67); // adventure/shoot_arrow
    }
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_totem_used(store: AdvancementStore&, username: const u8[:]) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 48); // adventure/root
    adv_or_bit(lo, hi, 69); // adventure/totem_of_undying
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_tame_animal(store: AdvancementStore&, username: const u8[:]) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 95);  // husbandry/root
    adv_or_bit(lo, hi, 100); // husbandry/tame_an_animal
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_breed_animal(store: AdvancementStore&, username: const u8[:]) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 95); // husbandry/root
    adv_or_bit(lo, hi, 97); // husbandry/breed_an_animal
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_plant_seed(store: AdvancementStore&, username: const u8[:]) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 95);  // husbandry/root
    adv_or_bit(lo, hi, 106); // husbandry/plant_seed
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_fish_caught(store: AdvancementStore&, username: const u8[:]) -> i32 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    adv_or_bit(lo, hi, 95);  // husbandry/root
    adv_or_bit(lo, hi, 102); // husbandry/fishy_business
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_consume_food(store: AdvancementStore&, username: const u8[:]) -> i32 {
    let lo, hi = adv_bit_at(95); // husbandry/root
    return adv_commit_trigger(store, username, lo, hi);
}

fn trigger_structure_entered(store: AdvancementStore&, username: const u8[:], raw_structure: const u8[:]) -> i32 {
    let lc = lower_copy96(raw_structure);
    let name = strip_minecraft_prefix(lc);
    var lo: u64 = 0;
    var hi: u64 = 0;
    if name == "stronghold" {
        adv_or_bit(lo, hi, 14); // story/follow_ender_eye
    } else if name == "bastion_remnant" || name == "bastion" {
        adv_or_bit(lo, hi, 18); // nether/find_bastion
    } else if name == "fortress" || name == "nether_fortress" {
        adv_or_bit(lo, hi, 21); // nether/find_fortress
    } else if name == "end_city" {
        adv_or_bit(lo, hi, 45); // end/find_end_city
    } else if name == "trial_chambers" || name == "trial_chamber" {
        adv_or_bit(lo, hi, 48); // adventure/root
        adv_or_bit(lo, hi, 62); // adventure/minecraft_trials_edition
    }
    return adv_commit_trigger(store, username, lo, hi);
}
