// Vanilla 26.3 Villager professions, workstation claiming, 5-tier trading,
// daily restocks (up to 2x/day), demand & gossip price modifiers, and Explorer Maps
// (including 26.3 Abandoned Camp maps).
namespace villager;

import std;
import math;
import gameplay.item;

const PROFESSION_COUNT:     i32 = 13;
const MAX_TIER:             u8  = 5;
const MAX_OFFERS:           i32 = 12;
const MAX_GOSSIP_ENTRIES:   i32 = 16;
const MAX_RESTOCKS_PER_DAY: u8  = 2;
const TICKS_PER_DAY:        i64 = 24000;
const WORK_START_TICK:      i64 = 2000;
const WORK_END_TICK:        i64 = 9000;
const RESTOCK_COOLDOWN:     i64 = 2400;
const WORKSTATION_RANGE_SQ: f64 = 16.0;

// Vanilla tier XP thresholds (Novice=0, Apprentice=10, Journeyman=70, Expert=150, Master=250).
const XP_NOVICE:     i32 = 0;
const XP_APPRENTICE: i32 = 10;
const XP_JOURNEYMAN: i32 = 70;
const XP_EXPERT:     i32 = 150;
const XP_MASTER:     i32 = 250;

enum Profession {
    Unemployed,
    Nitwit,
    Armorer,
    Butcher,
    Cartographer,
    Cleric,
    Farmer,
    Fisherman,
    Fletcher,
    Leatherworker,
    Librarian,
    Mason,
    Shepherd,
    Toolsmith,
    Weaponsmith,
}

enum ExplorerMapTarget {
    None,
    AbandonedCamp,
    OceanMonument,
    WoodlandMansion,
    TrialChambers,
    Village,
}

enum GossipKind {
    MajorPositive,
    MinorPositive,
    Trading,
    MinorNegative,
    MajorNegative,
}

struct TradeOffer {
    tier:             u8                = 1,
    buy_a_item:       u16               = 0,
    buy_a_count:      u8                = 1,
    buy_b_item:       u16               = 0,
    buy_b_count:      u8                = 0,
    sell_item:        u16               = 0,
    sell_count:       u8                = 1,
    uses:             u16               = 0,
    max_uses:         u16               = 12,
    villager_xp:      u16               = 2,
    price_multiplier: f32               = 0.05,
    demand:           i32               = 0,
    map_target:       ExplorerMapTarget = ExplorerMapTarget.None,
}

struct GossipEntry {
    player_id:      i64 = 0,
    major_positive: i32 = 0,
    minor_positive: i32 = 0,
    trading:        i32 = 0,
    minor_negative: i32 = 0,
    major_negative: i32 = 0,
}

struct Villager {
    id:                i64               = 0,
    x:                 f64               = 0.0,
    y:                 f64               = 64.0,
    z:                 f64               = 0.0,
    profession:        Profession        = Profession.Unemployed,
    tier:              u8                = 1,
    xp:                i32               = 0,
    has_workstation:   bool              = false,
    workstation_x:     i32               = 0,
    workstation_y:     i32               = 0,
    workstation_z:     i32               = 0,
    restocks_today:    u8                = 0,
    last_restock_day:  i64               = -1,
    last_restock_tick: i64               = -10000,
    offers:            TradeOffer[..12]  = [],
    gossip:            GossipEntry[..16] = [],
}

struct TradeResult {
    ok:          bool              = false,
    cost_a:      u8                = 0,
    buy_a_item:  u16               = 0,
    buy_b_item:  u16               = 0,
    buy_b_count: u8                = 0,
    sell_item:   u16               = 0,
    sell_count:  u8                = 0,
    leveled_up:  bool              = false,
    new_tier:    u8                = 1,
    map_target:  ExplorerMapTarget = ExplorerMapTarget.None,
}

fn resolve_item(bare_name: const u8[:]) -> u16 {
    let id = item::id_by_name(bare_name);
    if id != item::ITEM_AIR {
        return id;
    }
    var full: u8[..64] = "minecraft:";
    for c in bare_name {
        if full.len < 64 {
            full.push(c);
        }
    }
    return item::id_by_name(full);
}

fn is_job_profession(p: Profession) -> bool {
    return match p {
        Unemployed => false,
        Nitwit => false,
        _ => true,
    };
}

fn profession_name(p: Profession) -> const u8[:] {
    return match p {
        Unemployed => "unemployed",
        Nitwit => "nitwit",
        Armorer => "armorer",
        Butcher => "butcher",
        Cartographer => "cartographer",
        Cleric => "cleric",
        Farmer => "farmer",
        Fisherman => "fisherman",
        Fletcher => "fletcher",
        Leatherworker => "leatherworker",
        Librarian => "librarian",
        Mason => "mason",
        Shepherd => "shepherd",
        Toolsmith => "toolsmith",
        Weaponsmith => "weaponsmith",
    };
}

fn workstation_block_name(p: Profession) -> const u8[:] {
    return match p {
        Armorer => "blast_furnace",
        Butcher => "smoker",
        Cartographer => "cartography_table",
        Cleric => "brewing_stand",
        Farmer => "composter",
        Fisherman => "barrel",
        Fletcher => "fletching_table",
        Leatherworker => "cauldron",
        Librarian => "lectern",
        Mason => "stonecutter",
        Shepherd => "loom",
        Toolsmith => "smithing_table",
        Weaponsmith => "grindstone",
        _ => "",
    };
}

fn profession_for_workstation(block_name: const u8[:]) -> Profession {
    if block_name == "blast_furnace" || block_name == "minecraft:blast_furnace" { return Profession.Armorer; }
    if block_name == "smoker" || block_name == "minecraft:smoker" { return Profession.Butcher; }
    if block_name == "cartography_table" || block_name == "minecraft:cartography_table" { return Profession.Cartographer; }
    if block_name == "brewing_stand" || block_name == "minecraft:brewing_stand" { return Profession.Cleric; }
    if block_name == "composter" || block_name == "minecraft:composter" { return Profession.Farmer; }
    if block_name == "barrel" || block_name == "minecraft:barrel" { return Profession.Fisherman; }
    if block_name == "fletching_table" || block_name == "minecraft:fletching_table" { return Profession.Fletcher; }
    if block_name == "cauldron" || block_name == "minecraft:cauldron" { return Profession.Leatherworker; }
    if block_name == "lectern" || block_name == "minecraft:lectern" { return Profession.Librarian; }
    if block_name == "stonecutter" || block_name == "minecraft:stonecutter" { return Profession.Mason; }
    if block_name == "loom" || block_name == "minecraft:loom" { return Profession.Shepherd; }
    if block_name == "smithing_table" || block_name == "minecraft:smithing_table" { return Profession.Toolsmith; }
    if block_name == "grindstone" || block_name == "minecraft:grindstone" { return Profession.Weaponsmith; }
    return Profession.Unemployed;
}

fn explorer_map_target_name(t: ExplorerMapTarget) -> const u8[:] {
    return match t {
        None => "",
        AbandonedCamp => "minecraft:abandoned_camp",
        OceanMonument => "minecraft:monument",
        WoodlandMansion => "minecraft:mansion",
        TrialChambers => "minecraft:trial_chambers",
        Village => "minecraft:village",
    };
}

fn tier_xp_threshold(tier: u8) -> i32 {
    if tier <= 1 { return XP_NOVICE; }
    if tier == 2 { return XP_APPRENTICE; }
    if tier == 3 { return XP_JOURNEYMAN; }
    if tier == 4 { return XP_EXPERT; }
    return XP_MASTER;
}

fn tier_name(tier: u8) -> const u8[:] {
    if tier <= 1 { return "Novice"; }
    if tier == 2 { return "Apprentice"; }
    if tier == 3 { return "Journeyman"; }
    if tier == 4 { return "Expert"; }
    return "Master";
}

fn make_villager(id: i64, x: f64, y: f64, z: f64, is_nitwit: bool) -> Villager {
    return Villager {
        id:         id,
        x:          x,
        y:          y,
        z:          z,
        profession: if is_nitwit { Profession.Nitwit } else { Profession.Unemployed },
        tier:       1,
        xp:         0,
    };
}

fn push_offer(
    v:           Villager&,
    tier:        u8,
    buy_a_name:  const u8[:],
    buy_a_count: u8,
    buy_b_name:  const u8[:],
    buy_b_count: u8,
    sell_name:   const u8[:],
    sell_count:  u8,
    max_uses:    u16,
    xp:          u16,
    mult:        f32,
    map_target:  ExplorerMapTarget,
) {
    if v.offers.len >= MAX_OFFERS { return; }
    let buy_a = resolve_item(buy_a_name);
    let buy_b = if buy_b_count > 0 { resolve_item(buy_b_name) } else { item::ITEM_AIR };
    let sell = resolve_item(sell_name);
    v.offers.push(TradeOffer {
        tier:             tier,
        buy_a_item:       buy_a,
        buy_a_count:      buy_a_count,
        buy_b_item:       buy_b,
        buy_b_count:      buy_b_count,
        sell_item:        sell,
        sell_count:       sell_count,
        uses:             0,
        max_uses:         max_uses,
        villager_xp:      xp,
        price_multiplier: mult,
        demand:           0,
        map_target:       map_target,
    });
}

// Populates deterministic vanilla 26.3 offers for a given profession and tier (1..5).
fn unlock_tier_offers(v: Villager&, tier: u8) {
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
                push_offer(v, 5, "emerald", 11, "", 0, "diamond_helmet", 1, 3, 30, 0.2, ExplorerMapTarget.None);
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
                push_offer(v, 2, "glass_pane", 11, "", 0, "emerald", 1, 16, 10, 0.05, ExplorerMapTarget.None);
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
                push_offer(v, 4, "emerald", 1, "", 0, "cake", 1, 12, 15, 0.05, ExplorerMapTarget.None);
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
                push_offer(v, 4, "emerald", 1, "", 0, "terracotta", 1, 12, 15, 0.05, ExplorerMapTarget.None);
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
                push_offer(v, 4, "red_dye", 12, "", 0, "emerald", 1, 16, 30, 0.05, ExplorerMapTarget.None);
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

fn claim_workstation(v: Villager&, wx: i32, wy: i32, wz: i32, block_name: const u8[:]) -> bool {
    if v.profession == Profession.Nitwit {
        return false;
    }
    let target_prof = profession_for_workstation(block_name);
    if !is_job_profession(target_prof) {
        return false;
    }
    // Once a villager has earned XP, profession is locked: can only re-claim matching workstation.
    if v.xp > 0 && v.profession != target_prof {
        return false;
    }
    let changed = v.profession != target_prof;
    v.profession = target_prof;
    v.has_workstation = true;
    v.workstation_x = wx;
    v.workstation_y = wy;
    v.workstation_z = wz;
    if changed || v.offers.len == 0 {
        v.offers.clear();
        v.tier = 1;
        unlock_tier_offers(v, 1);
    }
    return true;
}

fn release_workstation(v: Villager&) {
    v.has_workstation = false;
    // Un-traded villagers revert to Unemployed and lose offers.
    if v.xp == 0 && v.profession != Profession.Nitwit {
        v.profession = Profession.Unemployed;
        v.tier = 1;
        v.offers.clear();
    }
}

fn find_or_add_gossip(v: Villager&, player_id: i64) -> i32 {
    for i in v.gossip.len {
        if v.gossip[i].player_id == player_id {
            return i as i32;
        }
    }
    if v.gossip.len < MAX_GOSSIP_ENTRIES {
        let idx = v.gossip.len as i32;
        v.gossip.push(GossipEntry { player_id: player_id });
        return idx;
    }
    return -1;
}

fn clamp_i32(v: i32, lo: i32, hi: i32) -> i32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn add_gossip(v: Villager&, player_id: i64, kind: GossipKind, delta: i32) {
    if delta <= 0 { return; }
    let idx = find_or_add_gossip(v, player_id);
    if idx < 0 { return; }
    match kind {
        MajorPositive => {
            v.gossip[idx].major_positive = clamp_i32(v.gossip[idx].major_positive + delta, 0, 100);
        },
        MinorPositive => {
            v.gossip[idx].minor_positive = clamp_i32(v.gossip[idx].minor_positive + delta, 0, 200);
        },
        Trading => {
            v.gossip[idx].trading = clamp_i32(v.gossip[idx].trading + delta, 0, 25);
        },
        MinorNegative => {
            v.gossip[idx].minor_negative = clamp_i32(v.gossip[idx].minor_negative + delta, 0, 200);
        },
        MajorNegative => {
            v.gossip[idx].major_negative = clamp_i32(v.gossip[idx].major_negative + delta, 0, 100);
        },
    }
}

fn reputation_for(v: Villager&, player_id: i64) -> i32 {
    for g in v.gossip {
        if g.player_id == player_id {
            return g.major_positive * 5 + g.minor_positive + g.trading - g.minor_negative - g.major_negative * 5;
        }
    }
    return 0;
}

// Vanilla demand + gossip reputation + Hero of the Village price calculation.
fn effective_buy_a_cost(offer: TradeOffer, reputation: i32, hero_level: u8) -> u8 {
    let base = offer.buy_a_count as i32;
    let demand_adj = floor((base as f64) * offer.demand * offer.price_multiplier) as i32;
    let rep_adj = -(floor((reputation as f64) * offer.price_multiplier) as i32);
    var hero_adj: i32 = 0;
    if hero_level > 0 {
        let pct = 0.3 + 0.0625 * ((hero_level - 1) as f64);
        var disc = floor(base * pct) as i32;
        if disc < 1 { disc = 1; }
        hero_adj = -disc;
    }
    let final_cost = clamp_i32(base + demand_adj + rep_adj + hero_adj, 1, 64);
    return final_cost as u8;
}

fn execute_trade(v: Villager&, offer_idx: i32, player_id: i64, hero_level: u8) -> TradeResult {
    var res = TradeResult {};
    if offer_idx < 0 || offer_idx >= (v.offers.len as i32) {
        return res;
    }
    let off = v.offers[offer_idx];
    if off.uses >= off.max_uses {
        return res;
    }
    let rep = reputation_for(v, player_id);
    let cost_a = effective_buy_a_cost(off, rep, hero_level);

    v.offers[offer_idx].uses++;
    v.xp += off.villager_xp;
    add_gossip(v, player_id, GossipKind.Trading, 2);

    var leveled = false;
    while v.tier < MAX_TIER && v.xp >= tier_xp_threshold(v.tier + 1) {
        v.tier++;
        unlock_tier_offers(v, v.tier);
        leveled = true;
    }

    res.ok = true;
    res.cost_a = cost_a;
    res.buy_a_item = off.buy_a_item;
    res.buy_b_item = off.buy_b_item;
    res.buy_b_count = off.buy_b_count;
    res.sell_item = off.sell_item;
    res.sell_count = off.sell_count;
    res.leveled_up = leveled;
    res.new_tier = v.tier;
    res.map_target = off.map_target;
    return res;
}

fn needs_restock(v: Villager&) -> bool {
    for off in v.offers {
        if off.uses > 0 {
            return true;
        }
    }
    return false;
}

// Vanilla daily restock: up to 2x/day during working hours (2000..9000) at workstation.
fn try_restock(v: Villager&, world_tick: i64) -> bool {
    if !v.has_workstation || !is_job_profession(v.profession) {
        return false;
    }
    let dx = v.x - (v.workstation_x + 0.5);
    let dy = v.y - (v.workstation_y + 0.5);
    let dz = v.z - (v.workstation_z + 0.5);
    if dx * dx + dy * dy + dz * dz > WORKSTATION_RANGE_SQ {
        return false;
    }

    let day = world_tick / TICKS_PER_DAY;
    let time_of_day = world_tick % TICKS_PER_DAY;
    if time_of_day < WORK_START_TICK || time_of_day > WORK_END_TICK {
        return false;
    }

    if day != v.last_restock_day {
        v.restocks_today = 0;
        v.last_restock_day = day;
    }
    if v.restocks_today >= MAX_RESTOCKS_PER_DAY {
        return false;
    }
    if world_tick - v.last_restock_tick < RESTOCK_COOLDOWN {
        return false;
    }
    if !needs_restock(v) {
        return false;
    }

    for &off in v.offers {
        let delta = (off.uses as i32) - (off.max_uses - off.uses);
        off.demand += delta;
        if off.demand < 0 { off.demand = 0; }
        off.uses = 0;
    }
    v.restocks_today++;
    v.last_restock_tick = world_tick;
    return true;
}
