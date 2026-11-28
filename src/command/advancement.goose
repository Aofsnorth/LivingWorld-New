// Vanilla Java 26.3 per-player Advancement state tracking (story, nether, end trees),
// parent/child DAG traversal (only/from/through/until/everything), and core gameplay triggers.
namespace command;

import std;
import world.world;
import command.parser;

const ADV_COUNT: i64 = 30;

struct AdvancementSpec {
    id:        const u8[:] = "",
    parent_id: i64         = -1, // -1 for root advancements
    tree:      const u8[:] = "",
}

struct PlayerAdvancements {
    username:       u8[..32] = "",
    completed_mask: u64      = 0,
    trigger_count:  i32      = 0,
}

root struct AdvancementStore {
    players: PlayerAdvancements[>..] = [],
}

var g_advancements = AdvancementStore {};

fn reset_advancements() {
    g_advancements.players.clear();
}

fn advancement_spec_at(idx: i64) -> AdvancementSpec {
    return match idx {
        // Story tree (0..15)
        0 => AdvancementSpec { id: "minecraft:story/root", parent_id: -1, tree: "story" },
        1 => AdvancementSpec { id: "minecraft:story/mine_stone", parent_id: 0, tree: "story" },
        2 => AdvancementSpec { id: "minecraft:story/upgrade_tools", parent_id: 1, tree: "story" },
        3 => AdvancementSpec { id: "minecraft:story/smelt_iron", parent_id: 2, tree: "story" },
        4 => AdvancementSpec { id: "minecraft:story/obtain_armor", parent_id: 3, tree: "story" },
        5 => AdvancementSpec { id: "minecraft:story/lava_bucket", parent_id: 3, tree: "story" },
        6 => AdvancementSpec { id: "minecraft:story/iron_tools", parent_id: 3, tree: "story" },
        7 => AdvancementSpec { id: "minecraft:story/deflect_arrow", parent_id: 4, tree: "story" },
        8 => AdvancementSpec { id: "minecraft:story/form_obsidian", parent_id: 5, tree: "story" },
        9 => AdvancementSpec { id: "minecraft:story/mine_diamond", parent_id: 6, tree: "story" },
        10 => AdvancementSpec { id: "minecraft:story/enter_the_nether", parent_id: 8, tree: "story" },
        11 => AdvancementSpec { id: "minecraft:story/shiny_gear", parent_id: 9, tree: "story" },
        12 => AdvancementSpec { id: "minecraft:story/enchant_item", parent_id: 9, tree: "story" },
        13 => AdvancementSpec { id: "minecraft:story/cure_zombie_villager", parent_id: 10, tree: "story" },
        14 => AdvancementSpec { id: "minecraft:story/follow_ender_eye", parent_id: 10, tree: "story" },
        15 => AdvancementSpec { id: "minecraft:story/enter_the_end", parent_id: 14, tree: "story" },
        // Nether tree (16..23)
        16 => AdvancementSpec { id: "minecraft:nether/root", parent_id: -1, tree: "nether" },
        17 => AdvancementSpec { id: "minecraft:nether/return_to_sender", parent_id: 16, tree: "nether" },
        18 => AdvancementSpec { id: "minecraft:nether/find_bastion", parent_id: 16, tree: "nether" },
        19 => AdvancementSpec { id: "minecraft:nether/obtain_ancient_debris", parent_id: 16, tree: "nether" },
        20 => AdvancementSpec { id: "minecraft:nether/find_fortress", parent_id: 16, tree: "nether" },
        21 => AdvancementSpec { id: "minecraft:nether/obtain_blaze_rod", parent_id: 20, tree: "nether" },
        22 => AdvancementSpec { id: "minecraft:nether/brew_potion", parent_id: 21, tree: "nether" },
        23 => AdvancementSpec { id: "minecraft:nether/summon_wither", parent_id: 21, tree: "nether" },
        // End tree (24..29)
        24 => AdvancementSpec { id: "minecraft:end/root", parent_id: -1, tree: "end" },
        25 => AdvancementSpec { id: "minecraft:end/kill_dragon", parent_id: 24, tree: "end" },
        26 => AdvancementSpec { id: "minecraft:end/dragon_egg", parent_id: 25, tree: "end" },
        27 => AdvancementSpec { id: "minecraft:end/enter_end_gateway", parent_id: 25, tree: "end" },
        28 => AdvancementSpec { id: "minecraft:end/find_end_city", parent_id: 27, tree: "end" },
        29 => AdvancementSpec { id: "minecraft:end/elytra", parent_id: 28, tree: "end" },
        _ => AdvancementSpec {},
    };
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

fn adv_bit(idx: i64) -> u64 {
    return (1 as u64) << (idx as u64);
}

fn adv_all_mask() -> u64 {
    return ((1 as u64) << (ADV_COUNT as u64)) - 1;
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

fn adv_has(store: AdvancementStore&, username: const u8[:], adv_id: const u8[:]) -> bool {
    let aidx = find_advancement_index(adv_id);
    if aidx < 0 { return false; }
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return false; }
    return (store.players[pidx].completed_mask & adv_bit(aidx)) != 0;
}

fn adv_completed_count(store: AdvancementStore&, username: const u8[:]) -> i32 {
    let pidx = find_adv_player_index(store, username);
    if pidx < 0 { return 0; }
    return popcount_u64(store.players[pidx].completed_mask);
}

fn adv_ancestors_mask(idx: i64) -> u64 {
    var mask: u64 = 0;
    var cur = idx;
    var steps: i32 = 0;
    while cur >= 0 && cur < ADV_COUNT && steps < 32 {
        mask = mask | adv_bit(cur);
        cur = advancement_spec_at(cur).parent_id;
        steps++;
    }
    return mask;
}

fn adv_descendants_mask(idx: i64) -> u64 {
    var mask: u64 = adv_bit(idx);
    var changed = true;
    while changed {
        changed = false;
        for i in ADV_COUNT {
            let b = adv_bit(i);
            if (mask & b) != 0 { continue; }
            let par = advancement_spec_at(i).parent_id;
            if par >= 0 && (mask & adv_bit(par)) != 0 {
                mask = mask | b;
                changed = true;
            }
        }
    }
    return mask;
}

// Compute mask for vanilla /advancement mode: "everything", "only", "from", "until", "through".
fn adv_mode_mask(mode: const u8[:], adv_idx: i64) -> u64, bool {
    if mode == "everything" { return adv_all_mask(), true; }
    if adv_idx < 0 || adv_idx >= ADV_COUNT { return 0, false; }
    if mode == "only" { return adv_bit(adv_idx), true; }
    if mode == "from" { return adv_descendants_mask(adv_idx), true; }
    if mode == "until" { return adv_ancestors_mask(adv_idx), true; }
    if mode == "through" { return adv_ancestors_mask(adv_idx) | adv_descendants_mask(adv_idx), true; }
    return 0, false;
}

// Grant or revoke a bitmask of advancements for one player; returns number of changed advancements.
fn adv_apply_mask(store: AdvancementStore&, username: const u8[:], mask: u64, granting: bool) -> i32 {
    let pidx = ensure_adv_player(store, username);
    let prev = store.players[pidx].completed_mask;
    let next = if granting { prev | mask } else { prev & (~mask) };
    store.players[pidx].completed_mask = next;
    return popcount_u64(prev ^ next);
}

// Core gameplay triggers (deterministic, zero-heap).
fn trigger_inventory_changed(store: AdvancementStore&, username: const u8[:], raw_item: const u8[:]) -> i32 {
    let lc = lower_copy96(raw_item);
    let item_name = strip_minecraft_prefix(lc);
    var mask: u64 = 0;
    if item_name == "crafting_table" || item_name == "oak_log" || item_name == "spruce_log" || item_name == "birch_log" {
        mask = mask | adv_bit(0); // story/root
    }
    if item_name == "cobblestone" || item_name == "cobbled_deepslate" || item_name == "blackstone" {
        mask = mask | adv_bit(0) | adv_bit(1); // story/mine_stone
    }
    if item_name == "stone_pickaxe" {
        mask = mask | adv_bit(2); // story/upgrade_tools
    }
    if item_name == "iron_ingot" {
        mask = mask | adv_bit(3); // story/smelt_iron
    }
    if item_name == "iron_helmet" || item_name == "iron_chestplate" || item_name == "iron_leggings" || item_name == "iron_boots" {
        mask = mask | adv_bit(4); // story/obtain_armor
    }
    if item_name == "lava_bucket" {
        mask = mask | adv_bit(5); // story/lava_bucket
    }
    if item_name == "iron_pickaxe" {
        mask = mask | adv_bit(6); // story/iron_tools
    }
    if item_name == "obsidian" {
        mask = mask | adv_bit(8); // story/form_obsidian
    }
    if item_name == "diamond" {
        mask = mask | adv_bit(9); // story/mine_diamond
    }
    if item_name == "diamond_helmet" || item_name == "diamond_chestplate" || item_name == "diamond_leggings" || item_name == "diamond_boots" {
        mask = mask | adv_bit(11); // story/shiny_gear
    }
    if item_name == "ancient_debris" {
        mask = mask | adv_bit(19); // nether/obtain_ancient_debris
    }
    if item_name == "blaze_rod" {
        mask = mask | adv_bit(21); // nether/obtain_blaze_rod
    }
    if item_name == "dragon_egg" {
        mask = mask | adv_bit(26); // end/dragon_egg
    }
    if item_name == "elytra" {
        mask = mask | adv_bit(29); // end/elytra
    }
    if mask == 0 { return 0; }
    let pidx = ensure_adv_player(store, username);
    store.players[pidx].trigger_count++;
    return adv_apply_mask(store, username, mask, true);
}

fn trigger_dimension_changed(store: AdvancementStore&, username: const u8[:], dim: i32) -> i32 {
    var mask: u64 = 0;
    if dim == world::DIM_NETHER {
        mask = adv_bit(10) | adv_bit(16); // story/enter_the_nether + nether/root
    } else if dim == world::DIM_END {
        mask = adv_bit(15) | adv_bit(24); // story/enter_the_end + end/root
    }
    if mask == 0 { return 0; }
    let pidx = ensure_adv_player(store, username);
    store.players[pidx].trigger_count++;
    return adv_apply_mask(store, username, mask, true);
}

fn trigger_entity_killed(store: AdvancementStore&, username: const u8[:], raw_mob: const u8[:]) -> i32 {
    let lc = lower_copy96(raw_mob);
    let mob_name = strip_minecraft_prefix(lc);
    var mask: u64 = 0;
    if mob_name == "ender_dragon" {
        mask = adv_bit(25); // end/kill_dragon
    } else if mob_name == "ghast" {
        mask = adv_bit(17); // nether/return_to_sender
    }
    if mask == 0 { return 0; }
    let pidx = ensure_adv_player(store, username);
    store.players[pidx].trigger_count++;
    return adv_apply_mask(store, username, mask, true);
}
