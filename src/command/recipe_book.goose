// Vanilla Java 26.3 per-player Recipe Book tracking (unlock/lock, /recipe give|take).
//
// Invariants:
// - `RECIPE_BOOK_COUNT == 43` (< 64), so all tracked recipes fit in a single `u64` bitmask
//   (`unlocked_mask`) masked by `recipe_all_mask()`.
// - Lookups match case-insensitively with or without the `minecraft:` namespace prefix and return
//   -1 / `false` for unknown recipe IDs or players.
namespace command;

import std;
import command.parser;
import command.advancement;

const RECIPE_BOOK_COUNT: i64 = 43;

struct PlayerRecipeBook {
    username:            u8[..32] = "",
    unlocked_mask:       u64      = 0,
    gui_open:            bool     = false,
    filtering_craftable: bool     = false,
}

root struct RecipeBookStore {
    players: PlayerRecipeBook[>..] = [],
}

var g_recipe_book = RecipeBookStore {};

fn reset_recipe_book() {
    g_recipe_book.players.clear();
}

fn recipe_id_at(idx: i64) -> const u8[:] {
    return match idx {
        0 => "minecraft:oak_planks",
        1 => "minecraft:stick",
        2 => "minecraft:crafting_table",
        3 => "minecraft:wooden_pickaxe",
        4 => "minecraft:stone_pickaxe",
        5 => "minecraft:furnace",
        6 => "minecraft:torch",
        7 => "minecraft:chest",
        8 => "minecraft:iron_pickaxe",
        9 => "minecraft:iron_sword",
        10 => "minecraft:shield",
        11 => "minecraft:bucket",
        12 => "minecraft:diamond_pickaxe",
        13 => "minecraft:diamond_sword",
        14 => "minecraft:enchanting_table",
        15 => "minecraft:anvil",
        16 => "minecraft:bread",
        17 => "minecraft:cake",
        18 => "minecraft:golden_apple",
        19 => "minecraft:bow",
        20 => "minecraft:arrow",
        21 => "minecraft:white_bed",
        22 => "minecraft:straw_bed",
        23 => "minecraft:decorated_pot",
        24 => "minecraft:ender_eye",
        25 => "minecraft:brewing_stand",
        26 => "minecraft:blaze_powder",
        27 => "minecraft:netherite_ingot",
        28 => "minecraft:compass",
        29 => "minecraft:clock",
        30 => "minecraft:piston",
        31 => "minecraft:repeater",
        32 => "minecraft:copper_pickaxe",
        33 => "minecraft:copper_sword",
        34 => "minecraft:copper_axe",
        35 => "minecraft:copper_shovel",
        36 => "minecraft:copper_hoe",
        37 => "minecraft:copper_helmet",
        38 => "minecraft:copper_chestplate",
        39 => "minecraft:copper_leggings",
        40 => "minecraft:copper_boots",
        41 => "minecraft:copper_nugget",
        42 => "minecraft:copper_ingot",
        _ => "",
    };
}

fn find_recipe_index(raw_id: const u8[:]) -> i64 {
    let lc = lower_copy96(raw_id);
    let stripped = strip_minecraft_prefix(lc);
    for i in RECIPE_BOOK_COUNT {
        let rid = recipe_id_at(i);
        if rid == lc || strip_minecraft_prefix(rid) == stripped {
            return i;
        }
    }
    return -1;
}

fn find_recipe_player_index(store: RecipeBookStore&, username: const u8[:]) -> i64 {
    for i in store.players.len {
        if eq_ci(store.players[i].username, username) { return i; }
    }
    return -1;
}

fn ensure_recipe_player(store: RecipeBookStore&, username: const u8[:]) -> i64 {
    let idx = find_recipe_player_index(store, username);
    if idx >= 0 { return idx; }
    var rec = PlayerRecipeBook {};
    rec.username = lower_copy32(username);
    store.players.push(rec);
    return store.players.len - 1;
}

fn recipe_bit(idx: i64) -> u64 {
    return (1 as u64) << (idx as u64);
}

fn recipe_all_mask() -> u64 {
    return ((1 as u64) << (RECIPE_BOOK_COUNT as u64)) - 1;
}

fn recipe_has(store: RecipeBookStore&, username: const u8[:], recipe_id: const u8[:]) -> bool {
    let ridx = find_recipe_index(recipe_id);
    if ridx < 0 { return false; }
    let pidx = find_recipe_player_index(store, username);
    if pidx < 0 { return false; }
    return (store.players[pidx].unlocked_mask & recipe_bit(ridx)) != 0;
}

fn recipe_unlocked_count(store: RecipeBookStore&, username: const u8[:]) -> i32 {
    let pidx = find_recipe_player_index(store, username);
    if pidx < 0 { return 0; }
    return popcount_u64(store.players[pidx].unlocked_mask);
}

fn recipe_apply_mask(store: RecipeBookStore&, username: const u8[:], mask: u64, unlocking: bool) -> i32 {
    let pidx = ensure_recipe_player(store, username);
    let prev = store.players[pidx].unlocked_mask;
    let next = if unlocking { prev | mask } else { prev & (~mask) };
    store.players[pidx].unlocked_mask = next;
    return popcount_u64(prev ^ next);
}

fn unlock_recipe(store: RecipeBookStore&, username: const u8[:], recipe_id: const u8[:]) -> i32 {
    let ridx = find_recipe_index(recipe_id);
    if ridx < 0 { return 0; }
    return recipe_apply_mask(store, username, recipe_bit(ridx), true);
}

fn lock_recipe(store: RecipeBookStore&, username: const u8[:], recipe_id: const u8[:]) -> i32 {
    let ridx = find_recipe_index(recipe_id);
    if ridx < 0 { return 0; }
    return recipe_apply_mask(store, username, recipe_bit(ridx), false);
}

fn unlock_all_recipes(store: RecipeBookStore&, username: const u8[:]) -> i32 {
    return recipe_apply_mask(store, username, recipe_all_mask(), true);
}

fn lock_all_recipes(store: RecipeBookStore&, username: const u8[:]) -> i32 {
    return recipe_apply_mask(store, username, recipe_all_mask(), false);
}
