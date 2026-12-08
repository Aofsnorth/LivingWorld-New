// Vanilla 26.3 deterministic 5-tier trade offer tables for all 13 villager professions,
// official 26.3 trade_set amounts, trade_rebalance biome books, and Wandering Trader
// buying/common/uncommon trade pools.
namespace villager;

import std;
import gameplay.item;
import entity.villager.types;

const WANDERING_TRADER_DESPAWN_TICKS:  i32 = 48000; // 40 minutes
const WANDERING_TRADER_SPAWN_INTERVAL: i32 = 24000; // 1 in-game day
const WANDERING_TRADER_CHANCE_STEP:    i32 = 25;    // +2.5% per day
const WANDERING_TRADER_CHANCE_MAX:     i32 = 75;    // 7.5% cap

enum VillagerBiome {
    Desert,
    Jungle,
    Plains,
    Savanna,
    Snow,
    Swamp,
    Taiga,
}

struct WanderingTrader {
    id:             i64              = 0,
    x:              f64              = 0.0,
    y:              f64              = 64.0,
    z:              f64              = 0.0,
    alive:          bool             = true,
    despawn_delay:  i32              = WANDERING_TRADER_DESPAWN_TICKS,
    buying_count:   u8               = 0,
    common_count:   u8               = 0,
    uncommon_count: u8               = 0,
    offers:         TradeOffer[..12] = [],
}

struct WanderingTraderSpawner {
    spawn_delay:  i32 = WANDERING_TRADER_SPAWN_INTERVAL,
    spawn_chance: i32 = WANDERING_TRADER_CHANCE_STEP,
}

// Official Java 26.3 data/minecraft/trade_set/<prof>/level_<1..5>.json amounts:
// Librarian level 5 selects 3 offers; all other 64 profession/tier sets select 2.
fn trade_set_amount_26_3(p: Profession, tier: u8) -> u8 {
    if !is_job_profession(p) || tier < 1 || tier > MAX_TIER {
        return 0;
    }
    if p == Profession.Librarian && tier == 5 {
        return 3;
    }
    return 2;
}

// Official Java 26.3 datapacks/trade_rebalance Master Librarian biome-specific books.
fn trade_rebalance_librarian_book(biome: VillagerBiome) -> const u8[:] {
    return match biome {
        Desert => "minecraft:efficiency",
        Jungle => "minecraft:unbreaking",
        Plains => "minecraft:protection",
        Savanna => "minecraft:sharpness",
        Snow => "minecraft:silk_touch",
        Swamp => "minecraft:mending",
        Taiga => "minecraft:fortune",
    };
}

fn viof_clamp_item_count(count: u8, item_id: u16) -> u8 {
    var max_cap: u8 = 64;
    if item_id != item::ITEM_AIR {
        let cap = item::max_stack(item_id);
        if cap >= 1 && cap <= 64 {
            max_cap = cap;
        }
    }
    if count < 1 { return 1; }
    if count > max_cap { return max_cap; }
    return count;
}

fn viof_sanitize_multiplier(mult: f32) -> f32 {
    if !(mult >= 0.0) { return 0.0; }
    if mult > 100.0 { return 100.0; }
    return mult;
}

fn viof_sanitize_coord(v: f64, fallback: f64) -> f64 {
    if !(v == v) || v > 30000000.0 || v < -30000000.0 {
        return fallback;
    }
    return v;
}

fn push_wt_offer(
    wt:          WanderingTrader&,
    buy_a_name:  const u8[:],
    buy_a_count: u8,
    sell_name:   const u8[:],
    sell_count:  u8,
    max_uses:    u16,
    mult:        f32,
) -> bool {
    if wt.offers.len >= MAX_OFFERS { return false; }
    if buy_a_count == 0 || sell_count == 0 || max_uses == 0 { return false; }
    let buy_a = resolve_item(buy_a_name);
    let sell = resolve_item(sell_name);
    if buy_a == item::ITEM_AIR || sell == item::ITEM_AIR { return false; }
    wt.offers.push(TradeOffer {
        tier:             1,
        buy_a_item:       buy_a,
        buy_a_count:      viof_clamp_item_count(buy_a_count, buy_a),
        buy_b_item:       item::ITEM_AIR,
        buy_b_count:      0,
        sell_item:        sell,
        sell_count:       viof_clamp_item_count(sell_count, sell),
        uses:             0,
        max_uses:         max_uses,
        villager_xp:      1,
        price_multiplier: viof_sanitize_multiplier(mult),
        demand:           0,
        map_target:       ExplorerMapTarget.None,
    });
    return true;
}

fn add_wt_buying_entry(wt: WanderingTrader&, idx: i32) -> bool {
    if idx == 0 { return push_wt_offer(wt, "potion", 1, "emerald", 1, 2, 0.05); }
    if idx == 1 { return push_wt_offer(wt, "water_bucket", 1, "emerald", 2, 2, 0.05); }
    if idx == 2 { return push_wt_offer(wt, "milk_bucket", 1, "emerald", 2, 2, 0.05); }
    if idx == 3 { return push_wt_offer(wt, "fermented_spider_eye", 1, "emerald", 3, 2, 0.05); }
    if idx == 4 { return push_wt_offer(wt, "baked_potato", 4, "emerald", 1, 2, 0.05); }
    if idx == 5 { return push_wt_offer(wt, "hay_block", 1, "emerald", 1, 2, 0.05); }
    return false;
}

fn add_wt_common_entry(wt: WanderingTrader&, idx: i32) -> bool {
    if idx == 0 { return push_wt_offer(wt, "emerald", 1, "white_dye", 3, 12, 0.05); }
    if idx == 1 { return push_wt_offer(wt, "emerald", 1, "dandelion", 1, 12, 0.05); }
    if idx == 2 { return push_wt_offer(wt, "emerald", 1, "poppy", 1, 12, 0.05); }
    if idx == 3 { return push_wt_offer(wt, "emerald", 1, "blue_orchid", 1, 8, 0.05); }
    if idx == 4 { return push_wt_offer(wt, "emerald", 1, "allium", 1, 12, 0.05); }
    if idx == 5 { return push_wt_offer(wt, "emerald", 1, "cornflower", 1, 12, 0.05); }
    if idx == 6 { return push_wt_offer(wt, "emerald", 5, "oak_sapling", 1, 8, 0.05); }
    if idx == 7 { return push_wt_offer(wt, "emerald", 5, "spruce_sapling", 1, 8, 0.05); }
    if idx == 8 { return push_wt_offer(wt, "emerald", 5, "birch_sapling", 1, 8, 0.05); }
    if idx == 9 { return push_wt_offer(wt, "emerald", 5, "jungle_sapling", 1, 8, 0.05); }
    if idx == 10 { return push_wt_offer(wt, "emerald", 5, "acacia_sapling", 1, 8, 0.05); }
    if idx == 11 { return push_wt_offer(wt, "emerald", 5, "dark_oak_sapling", 1, 8, 0.05); }
    if idx == 12 { return push_wt_offer(wt, "emerald", 5, "cherry_sapling", 1, 8, 0.05); }
    if idx == 13 { return push_wt_offer(wt, "emerald", 5, "pale_oak_sapling", 1, 8, 0.05); }
    if idx == 14 { return push_wt_offer(wt, "emerald", 3, "cactus", 1, 8, 0.05); }
    if idx == 15 { return push_wt_offer(wt, "emerald", 3, "brain_coral_block", 1, 8, 0.05); }
    if idx == 16 { return push_wt_offer(wt, "emerald", 3, "bubble_coral_block", 1, 8, 0.05); }
    if idx == 17 { return push_wt_offer(wt, "emerald", 1, "brown_mushroom", 3, 4, 0.05); }
    if idx == 18 { return push_wt_offer(wt, "emerald", 1, "beetroot_seeds", 1, 12, 0.05); }
    if idx == 19 { return push_wt_offer(wt, "emerald", 1, "moss_block", 2, 5, 0.05); }
    return false;
}

fn add_wt_uncommon_entry(wt: WanderingTrader&, idx: i32) -> bool {
    if idx == 0 { return push_wt_offer(wt, "emerald", 1, "packed_ice", 1, 6, 0.05); }
    if idx == 1 { return push_wt_offer(wt, "emerald", 6, "blue_ice", 1, 6, 0.05); }
    if idx == 2 { return push_wt_offer(wt, "emerald", 1, "gunpowder", 4, 2, 0.05); }
    if idx == 3 { return push_wt_offer(wt, "emerald", 3, "podzol", 3, 6, 0.05); }
    if idx == 4 { return push_wt_offer(wt, "emerald", 1, "acacia_log", 8, 4, 0.05); }
    if idx == 5 { return push_wt_offer(wt, "emerald", 1, "birch_log", 8, 4, 0.05); }
    if idx == 6 { return push_wt_offer(wt, "emerald", 1, "dark_oak_log", 8, 4, 0.05); }
    if idx == 7 { return push_wt_offer(wt, "emerald", 1, "jungle_log", 8, 4, 0.05); }
    if idx == 8 { return push_wt_offer(wt, "emerald", 1, "oak_log", 8, 4, 0.05); }
    if idx == 9 { return push_wt_offer(wt, "emerald", 1, "spruce_log", 8, 4, 0.05); }
    if idx == 10 { return push_wt_offer(wt, "emerald", 1, "cherry_log", 8, 4, 0.05); }
    if idx == 11 { return push_wt_offer(wt, "emerald", 1, "mangrove_log", 8, 4, 0.05); }
    if idx == 12 { return push_wt_offer(wt, "emerald", 1, "pale_oak_log", 8, 4, 0.05); }
    if idx == 13 { return push_wt_offer(wt, "emerald", 1, "poplar_log", 8, 4, 0.05); }
    if idx == 14 { return push_wt_offer(wt, "emerald", 1, "iron_pickaxe", 1, 1, 0.2); }
    if idx == 15 { return push_wt_offer(wt, "emerald", 5, "potion", 1, 1, 0.05); }
    return false;
}

// Spawns a Java 26.3 Wandering Trader with 2 buying + 5 common + 2 uncommon = 9 unique offers.
fn spawn_wandering_trader(id: i64, x: f64, y: f64, z: f64, r: rng&) -> WanderingTrader {
    var wt = WanderingTrader {
        id:            id,
        x:             viof_sanitize_coord(x, 0.0),
        y:             viof_sanitize_coord(y, 64.0),
        z:             viof_sanitize_coord(z, 0.0),
        alive:         true,
        despawn_delay: WANDERING_TRADER_DESPAWN_TICKS,
    };

    // Sample 2 unique buying trades from 6 official 26.3 buying trades (bounded + fallback scan).
    var buy_used:     bool[6] = [false, false, false, false, false, false];
    var buy_picked:   u8      = 0;
    var buy_attempts: i32     = 0;
    while buy_picked < 2 && buy_attempts < 64 {
        buy_attempts++;
        let pick = r.rand_int(6) as i32;
        if pick >= 0 && pick < 6 && !buy_used[pick] {
            buy_used[pick] = true;
            if add_wt_buying_entry(wt, pick) {
                buy_picked++;
            }
        }
    }
    var bi: i32 = 0;
    while buy_picked < 2 && bi < 6 {
        if !buy_used[bi] {
            buy_used[bi] = true;
            if add_wt_buying_entry(wt, bi) {
                buy_picked++;
            }
        }
        bi++;
    }
    wt.buying_count = buy_picked;

    // Sample 5 unique common trades from 20 representative 26.3 common trades (bounded + fallback scan).
    var com_used: bool[20] = [
        false, false, false, false, false, false, false, false, false, false,
        false, false, false, false, false, false, false, false, false, false,
    ];
    var com_picked:   u8  = 0;
    var com_attempts: i32 = 0;
    while com_picked < 5 && com_attempts < 128 {
        com_attempts++;
        let pick = r.rand_int(20) as i32;
        if pick >= 0 && pick < 20 && !com_used[pick] {
            com_used[pick] = true;
            if add_wt_common_entry(wt, pick) {
                com_picked++;
            }
        }
    }
    var ci: i32 = 0;
    while com_picked < 5 && ci < 20 {
        if !com_used[ci] {
            com_used[ci] = true;
            if add_wt_common_entry(wt, ci) {
                com_picked++;
            }
        }
        ci++;
    }
    wt.common_count = com_picked;

    // Sample 2 unique uncommon trades from all 16 official 26.3 uncommon trades (bounded + fallback scan).
    var unc_used: bool[16] = [
        false, false, false, false, false, false, false, false,
        false, false, false, false, false, false, false, false,
    ];
    var unc_picked:   u8  = 0;
    var unc_attempts: i32 = 0;
    while unc_picked < 2 && unc_attempts < 128 {
        unc_attempts++;
        let pick = r.rand_int(16) as i32;
        if pick >= 0 && pick < 16 && !unc_used[pick] {
            unc_used[pick] = true;
            if add_wt_uncommon_entry(wt, pick) {
                unc_picked++;
            }
        }
    }
    var ui: i32 = 0;
    while unc_picked < 2 && ui < 16 {
        if !unc_used[ui] {
            unc_used[ui] = true;
            if add_wt_uncommon_entry(wt, ui) {
                unc_picked++;
            }
        }
        ui++;
    }
    wt.uncommon_count = unc_picked;
    return wt;
}

// Populates deterministic vanilla 26.3 offers for a given profession and tier (1..5).
fn unlock_tier_offers(v: Villager&, tier: u8) {
    if tier < 1 || tier > MAX_TIER { return; }
    for off in v.offers {
        if off.tier == tier { return; }
    }
    let p = v.profession;
    if !is_job_profession(p) { return; }
    match p {
        Armorer => {
            if tier == 1 {
                push_offer(v, 1, "coal", 15, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 5, "", 0, "iron_helmet", 1, 12, 1, 0.2, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "iron_ingot", 4, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 36, "", 0, "bell", 1, 12, 5, 0.2, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "lava_bucket", 1, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 5, "", 0, "shield", 1, 12, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "emerald", 14, "", 0, "diamond_leggings", 1, 3, 15, 0.2, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 8, "", 0, "diamond_boots", 1, 3, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 16, "", 0, "diamond_chestplate", 1, 3, 30, 0.2, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 8, "", 0, "diamond_helmet", 1, 3, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        Butcher => {
            if tier == 1 {
                push_offer(v, 1, "chicken", 14, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "rabbit_stew", 1, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "coal", 15, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "cooked_porkchop", 5, 16, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "mutton", 7, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "beef", 10, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "dried_kelp_block", 10, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 1, "", 0, "cooked_chicken", 8, 16, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "sweet_berries", 10, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 1, "", 0, "cooked_beef", 5, 16, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Cartographer => {
            if tier == 1 {
                push_offer(v, 1, "paper", 24, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 7, "", 0, "map", 1, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "glass_pane", 11, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                // Java 26.3 Wilderness Bound: Abandoned Camp Explorer Map
                push_offer(v, 2, "emerald", 12, "compass", 1, "filled_map", 1, 12, 5, 0.2, ExplorerMapTarget.AbandonedCamp);
            } else if tier == 3 {
                push_offer(v, 3, "compass", 1, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 13, "compass", 1, "filled_map", 1, 12, 10, 0.2, ExplorerMapTarget.OceanMonument);
            } else if tier == 4 {
                push_offer(v, 4, "emerald", 7, "", 0, "item_frame", 1, 12, 15, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 14, "compass", 1, "filled_map", 1, 12, 15, 0.2, ExplorerMapTarget.WoodlandMansion);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 12, "compass", 1, "filled_map", 1, 12, 30, 0.2, ExplorerMapTarget.TrialChambers);
                push_offer(v, 5, "emerald", 8, "", 0, "globe_banner_pattern", 1, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Cleric => {
            if tier == 1 {
                push_offer(v, 1, "rotten_flesh", 32, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "redstone", 2, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "gold_ingot", 3, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "lapis_lazuli", 1, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "rabbit_foot", 2, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 4, "", 0, "glowstone", 1, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "glass_bottle", 9, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 5, "", 0, "ender_pearl", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "nether_wart", 22, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 3, "", 0, "experience_bottle", 1, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Farmer => {
            if tier == 1 {
                push_offer(v, 1, "wheat", 20, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "bread", 6, 16, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "pumpkin", 6, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "pumpkin_pie", 4, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "melon", 4, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 3, "", 0, "cookie", 18, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "emerald", 3, "", 0, "cake", 1, 12, 15, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 1, "", 0, "suspicious_stew", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 3, "", 0, "golden_carrot", 3, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 4, "", 0, "glistering_melon_slice", 3, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Fisherman => {
            if tier == 1 {
                push_offer(v, 1, "string", 20, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 3, "", 0, "cod_bucket", 1, 16, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "cod", 15, "", 0, "emerald", 1, 16, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 2, "", 0, "campfire", 1, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "salmon", 13, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 8, "", 0, "fishing_rod", 1, 3, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "tropical_fish", 6, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 1, "", 0, "cooked_salmon", 6, 16, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "pufferfish", 4, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "oak_boat", 1, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Fletcher => {
            if tier == 1 {
                push_offer(v, 1, "stick", 32, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "arrow", 16, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "flint", 26, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 2, "", 0, "bow", 1, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "string", 14, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 3, "", 0, "crossbow", 1, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "feather", 24, "", 0, "emerald", 1, 16, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 7, "", 0, "bow", 1, 3, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "tripwire_hook", 8, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 2, "arrow", 5, "tipped_arrow", 5, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Leatherworker => {
            if tier == 1 {
                push_offer(v, 1, "leather", 6, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 7, "", 0, "leather_chestplate", 1, 12, 1, 0.2, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "flint", 26, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 5, "", 0, "leather_helmet", 1, 12, 5, 0.2, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "rabbit_hide", 9, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 7, "", 0, "leather_chestplate", 1, 12, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "turtle_scute", 4, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 6, "", 0, "leather_horse_armor", 1, 12, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 6, "", 0, "saddle", 1, 12, 30, 0.2, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 5, "", 0, "leather_helmet", 1, 12, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        Librarian => {
            if tier == 1 {
                push_offer(v, 1, "paper", 24, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 9, "", 0, "bookshelf", 1, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "book", 4, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "lantern", 1, 12, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "ink_sac", 5, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 1, "", 0, "glass", 4, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "writable_book", 2, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 5, "", 0, "clock", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 20, "", 0, "name_tag", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 16, "book", 1, "enchanted_book", 1, 12, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        Mason => {
            if tier == 1 {
                push_offer(v, 1, "clay_ball", 10, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "brick", 10, 16, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "stone", 20, "", 0, "emerald", 1, 16, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "chiseled_stone_bricks", 4, 16, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "granite", 16, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 1, "", 0, "dripstone_block", 4, 16, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "quartz", 12, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 1, "", 0, "white_terracotta", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 1, "", 0, "quartz_pillar", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 1, "", 0, "quartz_block", 1, 12, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Shepherd => {
            if tier == 1 {
                push_offer(v, 1, "white_wool", 18, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 2, "", 0, "shears", 1, 12, 1, 0.05, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "white_dye", 12, "", 0, "emerald", 1, 16, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 1, "", 0, "white_wool", 1, 16, 5, 0.05, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "yellow_dye", 12, "", 0, "emerald", 1, 16, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 3, "", 0, "white_bed", 1, 12, 10, 0.05, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "brown_dye", 12, "", 0, "emerald", 1, 16, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 3, "", 0, "white_banner", 1, 12, 15, 0.05, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 2, "", 0, "painting", 3, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 1, "", 0, "white_carpet", 4, 16, 30, 0.05, ExplorerMapTarget.None);
            }
        },
        Toolsmith => {
            if tier == 1 {
                push_offer(v, 1, "coal", 15, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 1, "", 0, "stone_pickaxe", 1, 12, 1, 0.2, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "iron_ingot", 4, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 36, "", 0, "bell", 1, 12, 5, 0.2, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "flint", 30, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 4, "", 0, "diamond_hoe", 1, 3, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "diamond", 1, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 12, "", 0, "diamond_axe", 1, 3, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 13, "", 0, "diamond_pickaxe", 1, 3, 30, 0.2, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 11, "", 0, "diamond_shovel", 1, 3, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        Weaponsmith => {
            if tier == 1 {
                push_offer(v, 1, "coal", 15, "", 0, "emerald", 1, 16, 2, 0.05, ExplorerMapTarget.None);
                push_offer(v, 1, "emerald", 3, "", 0, "iron_axe", 1, 12, 1, 0.2, ExplorerMapTarget.None);
            } else if tier == 2 {
                push_offer(v, 2, "iron_ingot", 4, "", 0, "emerald", 1, 12, 10, 0.05, ExplorerMapTarget.None);
                push_offer(v, 2, "emerald", 36, "", 0, "bell", 1, 12, 5, 0.2, ExplorerMapTarget.None);
            } else if tier == 3 {
                push_offer(v, 3, "flint", 24, "", 0, "emerald", 1, 12, 20, 0.05, ExplorerMapTarget.None);
                push_offer(v, 3, "emerald", 7, "", 0, "iron_sword", 1, 3, 10, 0.2, ExplorerMapTarget.None);
            } else if tier == 4 {
                push_offer(v, 4, "diamond", 1, "", 0, "emerald", 1, 12, 30, 0.05, ExplorerMapTarget.None);
                push_offer(v, 4, "emerald", 12, "", 0, "diamond_axe", 1, 3, 15, 0.2, ExplorerMapTarget.None);
            } else if tier == 5 {
                push_offer(v, 5, "emerald", 13, "", 0, "diamond_sword", 1, 3, 30, 0.2, ExplorerMapTarget.None);
                push_offer(v, 5, "emerald", 17, "", 0, "diamond_axe", 1, 3, 30, 0.2, ExplorerMapTarget.None);
            }
        },
        _ => {},
    }
}
