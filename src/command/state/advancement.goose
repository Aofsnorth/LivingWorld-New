// Vanilla Java 26.3 per-player Advancement state tracking (128-bit bitmask across all 5 tabs),
// parent/child DAG traversal (only/from/through/until/everything), pending toast queue, and gameplay triggers.
//
// Invariants:
// - `StatStore` normalizes category (<= 24 B) and stat ID (<= 64 B) by lowercasing and stripping
//   any `minecraft:` prefix; `stat_get` returns 0 for absent entries.
// - Gameplay triggers (`trigger_inventory_changed`, etc.) are deterministic and zero-heap.
namespace command;

import std;
import world.world;
import command.parser.parser;
import command.data.advancement_data;

import command.state.advancement_store;

const ADV_MAX_STAT_ENTRIES: i64 = 16384;
const ADV_STAT_I64_MAX:     i64 = 9223372036854775807;
const ADV_STAT_I64_MIN:     i64 = (-9223372036854775807) - 1;

struct StatEntry {
    username: u8[..32] = "",
    category: u8[..24] = "",
    stat_id:  u8[..64] = "",
    value:    i64      = 0,
}

root struct StatStore {
    entries:      StatEntry[>..] = [],
    evict_cursor: i64            = 0,
}

var g_stats = StatStore {};

fn reset_stats() {
    g_stats.entries.clear();
    g_stats.evict_cursor = 0;
}

fn adv_sat_add_i64(a: i64, b: i64) -> i64 {
    if b > 0 && a > ADV_STAT_I64_MAX - b { return ADV_STAT_I64_MAX; }
    if b < 0 && a < ADV_STAT_I64_MIN - b { return ADV_STAT_I64_MIN; }
    return a + b;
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
    let uname = lower_copy32(username);
    let cat_lc = lower_copy96(raw_cat);
    let cat = strip_minecraft_prefix(cat_lc);
    let c_cmp: const u8[:] = if cat.len > 24 { cat[..24] } else { cat };
    let id_lc = lower_copy96(raw_id);
    let sid = strip_minecraft_prefix(id_lc);
    let s_cmp: const u8[:] = if sid.len > 64 { sid[..64] } else { sid };
    for i in store.entries.len {
        if eq_ci(store.entries[i].username, uname)
            && store.entries[i].category == c_cmp
            && store.entries[i].stat_id == s_cmp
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
    if store.entries.len >= ADV_MAX_STAT_ENTRIES {
        if store.evict_cursor < 0 { store.evict_cursor = 0; }
        let slot = store.evict_cursor % store.entries.len;
        store.entries[slot] = rec;
        store.evict_cursor = (slot + 1) % store.entries.len;
        return;
    }
    store.entries.push(rec);
}

fn stat_add(store: StatStore&, username: const u8[:], raw_cat: const u8[:], raw_id: const u8[:], delta: i64) {
    let idx = stat_find(store, username, raw_cat, raw_id);
    if idx >= 0 {
        store.entries[idx].value = adv_sat_add_i64(store.entries[idx].value, delta);
        return;
    }
    stat_set(store, username, raw_cat, raw_id, delta);
}

// Returns a 128-bit mask of advancements that have at least one granted criterion row for `username`.
fn adv_partial_progress_masks(store: AdvancementStore&, username: const u8[:]) -> u64, u64 {
    var lo: u64 = 0;
    var hi: u64 = 0;
    let uname = lower_copy32(username);
    for i in store.criteria.len {
        let idx = store.criteria[i].adv_idx as i64;
        if idx >= 0 && idx < ADV_COUNT && eq_ci(store.criteria[i].username, uname) {
            adv_or_bit(lo, hi, idx);
        }
    }
    return lo, hi;
}

// Returns a bitmask of canonical criteria indices (0..adv_criterion_count-1) granted for (username, adv_idx).
fn adv_criterion_bitmask(store: AdvancementStore&, username: const u8[:], adv_idx: i64) -> u32 {
    let cnt = adv_criterion_count(adv_idx);
    if cnt <= 0 { return 0; }
    var mask: u32 = 0;
    for ci in cnt {
        if ci >= 32 { break; }
        if adv_has_criterion(store, username, adv_idx, adv_criterion_name(adv_idx, ci)) {
            mask = mask | ((1 as u32) << (ci as u32));
        }
    }
    return mask;
}

fn adv_commit_criterion_trigger(
    store:     AdvancementStore&,
    username:  const u8[:],
    adv_idx:   i64,
    criterion: const u8[:],
) -> i32 {
    let lo_before, hi_before = adv_get_masks(store, username);
    let had_before = adv_has_bit(lo_before, hi_before, adv_idx);
    let granted_crit = adv_grant_criterion(store, username, adv_idx, criterion);
    if granted_crit {
        let pidx = ensure_adv_player(store, username);
        store.players[pidx].trigger_count++;
    }
    let lo_after, hi_after = adv_get_masks(store, username);
    if !had_before && adv_has_bit(lo_after, hi_after, adv_idx) {
        return 1;
    }
    return 0;
}

// Strips Java 26.3 `[component=...]` suffix from an item token before matching.
fn adv_strip_item_components(tok: const u8[:]) -> const u8[:] {
    for i in tok.len {
        if tok[i] == '[' { return tok[..i]; }
    }
    return tok;
}

// Comprehensive gameplay triggers (deterministic, zero-heap).
fn trigger_inventory_changed(store: AdvancementStore&, username: const u8[:], raw_item: const u8[:]) -> i32 {
    let lc = lower_copy96(adv_strip_item_components(raw_item));
    let item_name = strip_minecraft_prefix(lc);
    var lo: u64 = 0;
    var hi: u64 = 0;

    // Story tab triggers
    if item_name == "crafting_table" || item_name == "oak_log" || item_name == "spruce_log"
        || item_name == "birch_log" || item_name == "jungle_log" || item_name == "acacia_log"
        || item_name == "dark_oak_log" || item_name == "mangrove_log" || item_name == "cherry_log"
        || item_name == "pale_oak_log" || item_name == "poplar_log"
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
        // Vanilla Java 26.3: nether/netherite_armor requires all 4 netherite armor pieces.
        return adv_commit_criterion_trigger(store, username, 27, item_name);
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
    if item_name == "ochre_froglight" || item_name == "pearlescent_froglight" || item_name == "verdant_froglight" {
        // Vanilla Java 26.3: husbandry/froglights requires all 3 froglight variants.
        return adv_commit_criterion_trigger(store, username, 121, item_name);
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
        || mob_name == "wither" || mob_name == "creaking" || mob_name == "piglin"
        || mob_name == "zombified_piglin";
}

fn trigger_entity_killed(store: AdvancementStore&, username: const u8[:], raw_mob: const u8[:]) -> i32 {
    let lc = lower_copy96(raw_mob);
    let mob_name = strip_minecraft_prefix(lc);
    var lo: u64 = 0;
    var hi: u64 = 0;
    if mob_name == "ender_dragon" {
        adv_or_bit(lo, hi, 40); // end/kill_dragon
    } else if mob_name == "ghast" || mob_name == "breeze" || is_hostile_mob_name(mob_name) {
        // return_to_sender (ghast fireball) and blowback (breeze wind charge) require deflected kills.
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
