// Vanilla 26.3 Villager constants, professions, offer/gossip types, and metadata helpers.
namespace villager;

import std;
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
    major_positive: u8  = 0,
    minor_positive: u8  = 0,
    trading:        u8  = 0,
    minor_negative: u8  = 0,
    major_negative: u8  = 0,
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
    if bare_name.len == 0 {
        return item::ITEM_AIR;
    }
    let id = item::id_by_name(bare_name);
    if id != item::ITEM_AIR {
        return id;
    }
    if bare_name.len + 10 > 64 {
        return item::ITEM_AIR;
    }
    let colon: u8 = 58;
    for c in bare_name {
        if c == colon {
            return item::ITEM_AIR;
        }
    }
    var full: u8[..64] = "minecraft:";
    for c in bare_name {
        full.push(c);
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
        Unemployed => "none",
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
    if block_name == "cauldron" || block_name == "minecraft:cauldron"
        || block_name == "water_cauldron" || block_name == "minecraft:water_cauldron"
        || block_name == "lava_cauldron" || block_name == "minecraft:lava_cauldron"
        || block_name == "powder_snow_cauldron" || block_name == "minecraft:powder_snow_cauldron" {
        return Profession.Leatherworker;
    }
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
        Village => "minecraft:village_plains",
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
    if buy_a_count == 0 || sell_count == 0 || max_uses == 0 { return; }
    let buy_a = resolve_item(buy_a_name);
    let buy_b = if buy_b_count > 0 { resolve_item(buy_b_name) } else { item::ITEM_AIR };
    let sell = resolve_item(sell_name);
    if buy_a == item::ITEM_AIR || sell == item::ITEM_AIR { return; }
    if buy_b_count > 0 && buy_b == item::ITEM_AIR { return; }
    var clamped_tier = tier;
    if clamped_tier < 1 { clamped_tier = 1; }
    if clamped_tier > MAX_TIER { clamped_tier = MAX_TIER; }
    let safe_mult: f32 = if mult != mult || mult < 0.0 || mult > 100.0 { 0.0 } else { mult };
    v.offers.push(TradeOffer {
        tier:             clamped_tier,
        buy_a_item:       buy_a,
        buy_a_count:      buy_a_count,
        buy_b_item:       buy_b,
        buy_b_count:      buy_b_count,
        sell_item:        sell,
        sell_count:       sell_count,
        uses:             0,
        max_uses:         max_uses,
        villager_xp:      xp,
        price_multiplier: safe_mult,
        demand:           0,
        map_target:       map_target,
    });
}
