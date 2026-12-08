// Vanilla 26.3 structure chest classification and weighted SplitMix64 loot populator.
namespace container;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.container.types;

// --- Vanilla 26.3 structure chest loot populator -----------------------------------

const STRUCT_CHEST_DESERT_PYRAMID:  i32 = 1;
const STRUCT_CHEST_JUNGLE_TEMPLE:   i32 = 2;
const STRUCT_CHEST_DUNGEON:         i32 = 3;
const STRUCT_CHEST_VILLAGE:         i32 = 4;
const STRUCT_CHEST_MINESHAFT:       i32 = 5;
const STRUCT_CHEST_STRONGHOLD:      i32 = 6;
const STRUCT_CHEST_NETHER_FORTRESS: i32 = 7;
const STRUCT_CHEST_BASTION:         i32 = 8;
const STRUCT_CHEST_END_CITY:        i32 = 9;
const STRUCT_CHEST_ANCIENT_CITY:    i32 = 10;
const STRUCT_CHEST_TRIAL_CHAMBER:   i32 = 11;
const STRUCT_CHEST_SHIPWRECK:       i32 = 12;

struct StructMarkerIds {
    init: bool = false,
    // Desert pyramid
    tnt:                  u16 = 0,
    orange_terracotta:    u16 = 0,
    blue_terracotta:      u16 = 0,
    stone_pressure_plate: u16 = 0,
    sandstone:            u16 = 0,
    cut_sandstone:        u16 = 0,
    chiseled_sandstone:   u16 = 0,
    smooth_sandstone:     u16 = 0,
    // Dungeon / Jungle temple
    spawner:               u16 = 0,
    mossy_cobblestone:     u16 = 0,
    chiseled_stone_bricks: u16 = 0,
    dispenser:             u16 = 0,
    tripwire_hook:         u16 = 0,
    tripwire:              u16 = 0,
    sticky_piston:         u16 = 0,
    lever:                 u16 = 0,
    vine:                  u16 = 0,
    jungle_log:            u16 = 0,
    bamboo:                u16 = 0,
    // Village
    oak_planks:     u16 = 0,
    spruce_planks:  u16 = 0,
    birch_planks:   u16 = 0,
    acacia_planks:  u16 = 0,
    oak_log:        u16 = 0,
    spruce_log:     u16 = 0,
    hay_block:      u16 = 0,
    bookshelf:      u16 = 0,
    crafting_table: u16 = 0,
    furnace:        u16 = 0,
    dirt_path:      u16 = 0,
    // Mineshaft
    rail:           u16 = 0,
    powered_rail:   u16 = 0,
    cobweb:         u16 = 0,
    oak_fence:      u16 = 0,
    dark_oak_fence: u16 = 0,
    // Stronghold
    stone_bricks:         u16 = 0,
    mossy_stone_bricks:   u16 = 0,
    cracked_stone_bricks: u16 = 0,
    iron_bars:            u16 = 0,
    end_portal_frame:     u16 = 0,
    // Nether fortress
    nether_bricks:       u16 = 0,
    nether_brick_fence:  u16 = 0,
    nether_brick_stairs: u16 = 0,
    nether_wart:         u16 = 0,
    // Bastion remnant
    blackstone:               u16 = 0,
    polished_blackstone_brks: u16 = 0,
    gilded_blackstone:        u16 = 0,
    crying_obsidian:          u16 = 0,
    // End city
    purpur_block:     u16 = 0,
    purpur_pillar:    u16 = 0,
    end_stone_bricks: u16 = 0,
    end_rod:          u16 = 0,
    // Ancient city
    sculk:                u16 = 0,
    sculk_vein:           u16 = 0,
    sculk_sensor:         u16 = 0,
    sculk_shrieker:       u16 = 0,
    reinforced_deepslate: u16 = 0,
    // Trial chamber
    tuff_bricks:          u16 = 0,
    chiseled_tuff_bricks: u16 = 0,
    copper_bulb:          u16 = 0,
    waxed_copper_bulb:    u16 = 0,
    trial_spawner:        u16 = 0,
    vault:                u16 = 0,
    // Shipwreck / ocean ruins
    prismarine:      u16 = 0,
    dark_prismarine: u16 = 0,
    kelp:            u16 = 0,
    seagrass:        u16 = 0,
}

var g_struct_markers: StructMarkerIds = StructMarkerIds {};
var g_struct_bname:   u8[>..]         = [];

fn ensure_struct_markers() {
    if g_struct_markers.init { return; }
    g_struct_markers.tnt = blocks::id_by_name("minecraft:tnt");
    g_struct_markers.orange_terracotta = blocks::id_by_name("minecraft:orange_terracotta");
    g_struct_markers.blue_terracotta = blocks::id_by_name("minecraft:blue_terracotta");
    g_struct_markers.stone_pressure_plate = blocks::id_by_name("minecraft:stone_pressure_plate");
    g_struct_markers.sandstone = blocks::id_by_name("minecraft:sandstone");
    g_struct_markers.cut_sandstone = blocks::id_by_name("minecraft:cut_sandstone");
    g_struct_markers.chiseled_sandstone = blocks::id_by_name("minecraft:chiseled_sandstone");
    g_struct_markers.smooth_sandstone = blocks::id_by_name("minecraft:smooth_sandstone");
    g_struct_markers.spawner = blocks::id_by_name("minecraft:spawner");
    g_struct_markers.mossy_cobblestone = blocks::id_by_name("minecraft:mossy_cobblestone");
    g_struct_markers.chiseled_stone_bricks = blocks::id_by_name("minecraft:chiseled_stone_bricks");
    g_struct_markers.dispenser = blocks::id_by_name("minecraft:dispenser");
    g_struct_markers.tripwire_hook = blocks::id_by_name("minecraft:tripwire_hook");
    g_struct_markers.tripwire = blocks::id_by_name("minecraft:tripwire");
    g_struct_markers.sticky_piston = blocks::id_by_name("minecraft:sticky_piston");
    g_struct_markers.lever = blocks::id_by_name("minecraft:lever");
    g_struct_markers.vine = blocks::id_by_name("minecraft:vine");
    g_struct_markers.jungle_log = blocks::id_by_name("minecraft:jungle_log");
    g_struct_markers.bamboo = blocks::id_by_name("minecraft:bamboo");
    g_struct_markers.oak_planks = blocks::id_by_name("minecraft:oak_planks");
    g_struct_markers.spruce_planks = blocks::id_by_name("minecraft:spruce_planks");
    g_struct_markers.birch_planks = blocks::id_by_name("minecraft:birch_planks");
    g_struct_markers.acacia_planks = blocks::id_by_name("minecraft:acacia_planks");
    g_struct_markers.oak_log = blocks::id_by_name("minecraft:oak_log");
    g_struct_markers.spruce_log = blocks::id_by_name("minecraft:spruce_log");
    g_struct_markers.hay_block = blocks::id_by_name("minecraft:hay_block");
    g_struct_markers.bookshelf = blocks::id_by_name("minecraft:bookshelf");
    g_struct_markers.crafting_table = blocks::id_by_name("minecraft:crafting_table");
    g_struct_markers.furnace = blocks::id_by_name("minecraft:furnace");
    g_struct_markers.dirt_path = blocks::id_by_name("minecraft:dirt_path");
    g_struct_markers.rail = blocks::id_by_name("minecraft:rail");
    g_struct_markers.powered_rail = blocks::id_by_name("minecraft:powered_rail");
    g_struct_markers.cobweb = blocks::id_by_name("minecraft:cobweb");
    g_struct_markers.oak_fence = blocks::id_by_name("minecraft:oak_fence");
    g_struct_markers.dark_oak_fence = blocks::id_by_name("minecraft:dark_oak_fence");
    g_struct_markers.stone_bricks = blocks::id_by_name("minecraft:stone_bricks");
    g_struct_markers.mossy_stone_bricks = blocks::id_by_name("minecraft:mossy_stone_bricks");
    g_struct_markers.cracked_stone_bricks = blocks::id_by_name("minecraft:cracked_stone_bricks");
    g_struct_markers.iron_bars = blocks::id_by_name("minecraft:iron_bars");
    g_struct_markers.end_portal_frame = blocks::id_by_name("minecraft:end_portal_frame");
    g_struct_markers.nether_bricks = blocks::id_by_name("minecraft:nether_bricks");
    g_struct_markers.nether_brick_fence = blocks::id_by_name("minecraft:nether_brick_fence");
    g_struct_markers.nether_brick_stairs = blocks::id_by_name("minecraft:nether_brick_stairs");
    g_struct_markers.nether_wart = blocks::id_by_name("minecraft:nether_wart");
    g_struct_markers.blackstone = blocks::id_by_name("minecraft:blackstone");
    g_struct_markers.polished_blackstone_brks = blocks::id_by_name("minecraft:polished_blackstone_bricks");
    g_struct_markers.gilded_blackstone = blocks::id_by_name("minecraft:gilded_blackstone");
    g_struct_markers.crying_obsidian = blocks::id_by_name("minecraft:crying_obsidian");
    g_struct_markers.purpur_block = blocks::id_by_name("minecraft:purpur_block");
    g_struct_markers.purpur_pillar = blocks::id_by_name("minecraft:purpur_pillar");
    g_struct_markers.end_stone_bricks = blocks::id_by_name("minecraft:end_stone_bricks");
    g_struct_markers.end_rod = blocks::id_by_name("minecraft:end_rod");
    g_struct_markers.sculk = blocks::id_by_name("minecraft:sculk");
    g_struct_markers.sculk_vein = blocks::id_by_name("minecraft:sculk_vein");
    g_struct_markers.sculk_sensor = blocks::id_by_name("minecraft:sculk_sensor");
    g_struct_markers.sculk_shrieker = blocks::id_by_name("minecraft:sculk_shrieker");
    g_struct_markers.reinforced_deepslate = blocks::id_by_name("minecraft:reinforced_deepslate");
    g_struct_markers.tuff_bricks = blocks::id_by_name("minecraft:tuff_bricks");
    g_struct_markers.chiseled_tuff_bricks = blocks::id_by_name("minecraft:chiseled_tuff_bricks");
    g_struct_markers.copper_bulb = blocks::id_by_name("minecraft:copper_bulb");
    g_struct_markers.waxed_copper_bulb = blocks::id_by_name("minecraft:waxed_copper_bulb");
    g_struct_markers.trial_spawner = blocks::id_by_name("minecraft:trial_spawner");
    g_struct_markers.vault = blocks::id_by_name("minecraft:vault");
    g_struct_markers.prismarine = blocks::id_by_name("minecraft:prismarine");
    g_struct_markers.dark_prismarine = blocks::id_by_name("minecraft:dark_prismarine");
    g_struct_markers.kelp = blocks::id_by_name("minecraft:kelp");
    g_struct_markers.seagrass = blocks::id_by_name("minecraft:seagrass");
    g_struct_markers.init = true;
}

// Classify a world-generated structure chest from surrounding block state IDs and Y coordinate.
fn classify_structure_chest_kind(nearby_blocks: const u16[:], y: i32) -> i32 {
    ensure_struct_markers();
    let m = g_struct_markers;

    var has_pyramid_marker = false;
    var has_sandstone = false;
    var has_spawner = false;
    var has_mossy = false;
    var has_jungle_marker = false;
    var has_village_marker = false;
    var has_mineshaft_marker = false;
    var has_stronghold_marker = false;
    var has_fortress_marker = false;
    var has_bastion_marker = false;
    var has_end_city_marker = false;
    var has_ancient_city_marker = false;
    var has_trial_marker = false;
    var has_ocean_marker = false;
    var has_water = false;

    for i in nearby_blocks.len {
        let blk = nearby_blocks[i];
        if blk == blocks::AIR { continue; }
        if blocks::is_water(blk) {
            has_water = true;
            continue;
        }
        let d = blocks::default_state_id(blk);
        if d == blocks::AIR { continue; }
        if d == m.tnt || d == m.orange_terracotta || d == m.blue_terracotta || d == m.stone_pressure_plate {
            has_pyramid_marker = true;
        } else if d == m.sandstone || d == m.cut_sandstone || d == m.chiseled_sandstone || d == m.smooth_sandstone {
            has_sandstone = true;
        } else if d == m.spawner {
            has_spawner = true;
        } else if d == m.mossy_cobblestone {
            has_mossy = true;
        } else if d == m.chiseled_stone_bricks || d == m.dispenser || d == m.tripwire_hook || d == m.tripwire
            || d == m.sticky_piston || d == m.lever || d == m.vine || d == m.jungle_log || d == m.bamboo {
            has_jungle_marker = true;
        } else if d == m.oak_planks || d == m.spruce_planks || d == m.birch_planks || d == m.acacia_planks
            || d == m.oak_log || d == m.spruce_log || d == m.hay_block || d == m.bookshelf
            || d == m.crafting_table || d == m.furnace || d == m.dirt_path {
            has_village_marker = true;
        } else if d == m.rail || d == m.powered_rail || d == m.cobweb || d == m.oak_fence || d == m.dark_oak_fence {
            has_mineshaft_marker = true;
        } else if d == m.stone_bricks || d == m.mossy_stone_bricks || d == m.cracked_stone_bricks
            || d == m.iron_bars || d == m.end_portal_frame {
            has_stronghold_marker = true;
        } else if d == m.nether_bricks || d == m.nether_brick_fence || d == m.nether_brick_stairs || d == m.nether_wart {
            has_fortress_marker = true;
        } else if d == m.blackstone || d == m.polished_blackstone_brks || d == m.gilded_blackstone || d == m.crying_obsidian {
            has_bastion_marker = true;
        } else if d == m.purpur_block || d == m.purpur_pillar || d == m.end_stone_bricks || d == m.end_rod {
            has_end_city_marker = true;
        } else if d == m.sculk || d == m.sculk_vein || d == m.sculk_sensor || d == m.sculk_shrieker || d == m.reinforced_deepslate {
            has_ancient_city_marker = true;
        } else if d == m.tuff_bricks || d == m.chiseled_tuff_bricks || d == m.copper_bulb
            || d == m.waxed_copper_bulb || d == m.trial_spawner || d == m.vault {
            has_trial_marker = true;
        } else if d == m.prismarine || d == m.dark_prismarine || d == m.kelp || d == m.seagrass {
            has_ocean_marker = true;
        } else if !has_village_marker && y >= 55 {
            g_struct_bname.clear();
            blocks::append_name(blk, g_struct_bname);
            if item::has_suffix(g_struct_bname, "_bed") || item::has_suffix(g_struct_bname, "_door") {
                has_village_marker = true;
            }
        }
    }

    if has_trial_marker { return STRUCT_CHEST_TRIAL_CHAMBER; }
    if has_ancient_city_marker { return STRUCT_CHEST_ANCIENT_CITY; }
    if has_end_city_marker { return STRUCT_CHEST_END_CITY; }
    if has_bastion_marker { return STRUCT_CHEST_BASTION; }
    if has_fortress_marker { return STRUCT_CHEST_NETHER_FORTRESS; }
    if has_pyramid_marker { return STRUCT_CHEST_DESERT_PYRAMID; }
    if has_spawner { return STRUCT_CHEST_DUNGEON; }
    if has_mossy && has_jungle_marker { return STRUCT_CHEST_JUNGLE_TEMPLE; }
    if has_stronghold_marker && y < 55 { return STRUCT_CHEST_STRONGHOLD; }
    if has_mineshaft_marker && y < 55 { return STRUCT_CHEST_MINESHAFT; }
    if (has_ocean_marker || (has_water && has_village_marker)) && y <= 63 { return STRUCT_CHEST_SHIPWRECK; }
    if has_sandstone && !has_village_marker { return STRUCT_CHEST_DESERT_PYRAMID; }
    if has_village_marker && y >= 55 { return STRUCT_CHEST_VILLAGE; }
    if has_mossy {
        return if y >= 58 { STRUCT_CHEST_JUNGLE_TEMPLE } else { STRUCT_CHEST_DUNGEON };
    }
    return STRUCT_CHEST_DUNGEON;
}

fn loot_rng_seed(seed: u64, x: i32, y: i32, z: i32) -> u64 {
    let ux = x as! u64;
    let uy = y as! u64;
    let uz = z as! u64;
    var h: u64 = seed ^ 0x9E3779B97F4A7C15;
    h = (h ^ (ux * 0xBF58476D1CE4E5B9)) * 0x94D049BB133111EB;
    h = (h ^ (uy * 0x94D049BB133111EB)) * 0xBF58476D1CE4E5B9;
    h = (h ^ (uz * 0xD6E8FEB86659FD93)) * 0x9E3779B97F4A7C15;
    h ^= h >> 31;
    return if h == 0 { 0xCAFEBABE12345678 } else { h };
}

// Dimension-aware loot seed: identical to `loot_rng_seed` in Overworld (dim == 0),
// distinct deterministic stream for Nether/End chests sharing the same (x, y, z).
fn loot_rng_seed_dim(seed: u64, dim: i32, x: i32, y: i32, z: i32) -> u64 {
    if dim == 0 {
        return loot_rng_seed(seed, x, y, z);
    }
    let ud = dim as! u64;
    let mixed: u64 = (seed ^ (ud * 0x517CC1B727220A95)) * 0x9E3779B97F4A7C15;
    return loot_rng_seed(mixed, x, y, z);
}

fn loot_rng_next(state: u64&) -> u64 {
    state += 0x9E3779B97F4A7C15;
    var z: u64 = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn loot_rng_range(state: u64&, lo: i32, hi: i32) -> i32 {
    if hi <= lo { return lo; }
    let span: u64 = ((hi as i64) - lo + 1) as u64;
    return (lo + ((loot_rng_next(state) % span) as i64)) as i32;
}

fn loot_make_stack_id(id: u16, count: i32) -> item::ItemStack {
    if id == item::ITEM_AIR { return item::empty_stack(); }
    let max_st = item::max_stack(id) as i32;
    let cap = if max_st > 0 { max_st } else { 64 };
    var cnt = count;
    if cnt < 1 { cnt = 1; }
    if cnt > cap { cnt = cap; }
    return item::ItemStack { item_id: id, count: cnt as u8, durability: 0 };
}

fn loot_make_stack(name: const u8[:], fallback: u16, count: i32) -> item::ItemStack {
    return loot_make_stack_id(named_or(name, fallback), count);
}

struct StructLootIds {
    init:                   bool = false,
    diamond:                u16  = 0,
    emerald:                u16  = 0,
    gold_ingot:             u16  = 0,
    iron_ingot:             u16  = 0,
    lapis_lazuli:           u16  = 0,
    redstone:               u16  = 0,
    coal:                   u16  = 0,
    golden_apple:           u16  = 0,
    enchanted_golden_apple: u16  = 0,
    saddle:                 u16  = 0,
    iron_horse_armor:       u16  = 0,
    golden_horse_armor:     u16  = 0,
    diamond_horse_armor:    u16  = 0,
    bone:                   u16  = 0,
    rotten_flesh:           u16  = 0,
    gunpowder:              u16  = 0,
    sand:                   u16  = 0,
    string:                 u16  = 0,
    spider_eye:             u16  = 0,
    bamboo:                 u16  = 0,
    bread:                  u16  = 0,
    apple:                  u16  = 0,
    wheat:                  u16  = 0,
    potato:                 u16  = 0,
    oak_sapling:            u16  = 0,
    oak_log:                u16  = 0,
    bucket:                 u16  = 0,
    name_tag:               u16  = 0,
    rail:                   u16  = 0,
    torch:                  u16  = 0,
    melon_seeds:            u16  = 0,
    pumpkin_seeds:          u16  = 0,
    ender_pearl:            u16  = 0,
    iron_pickaxe:           u16  = 0,
    iron_sword:             u16  = 0,
    compass:                u16  = 0,
    book:                   u16  = 0,
    paper:                  u16  = 0,
    golden_sword:           u16  = 0,
    flint_and_steel:        u16  = 0,
    nether_wart:            u16  = 0,
    obsidian:               u16  = 0,
    netherite_scrap:        u16  = 0,
    ancient_debris:         u16  = 0,
    gilded_blackstone:      u16  = 0,
    crying_obsidian:        u16  = 0,
    golden_carrot:          u16  = 0,
    crossbow:               u16  = 0,
    magma_cream:            u16  = 0,
    beetroot_seeds:         u16  = 0,
    diamond_sword:          u16  = 0,
    diamond_pickaxe:        u16  = 0,
    diamond_chestplate:     u16  = 0,
    diamond_helmet:         u16  = 0,
    echo_shard:             u16  = 0,
    amethyst_shard:         u16  = 0,
    experience_bottle:      u16  = 0,
    glow_berries:           u16  = 0,
    sculk_catalyst:         u16  = 0,
    trial_key:              u16  = 0,
    ominous_trial_key:      u16  = 0,
    breeze_rod:             u16  = 0,
    wind_charge:            u16  = 0,
    cooked_beef:            u16  = 0,
    arrow:                  u16  = 0,
    honey_bottle:           u16  = 0,
    iron_nugget:            u16  = 0,
    gold_nugget:            u16  = 0,
    clock:                  u16  = 0,
    moss_block:             u16  = 0,
}

var g_struct_loot_ids: StructLootIds = StructLootIds {};

fn ensure_struct_loot_ids() {
    if g_struct_loot_ids.init { return; }
    g_struct_loot_ids.diamond = named_or("minecraft:diamond", item::ITEM_DIAMOND);
    g_struct_loot_ids.emerald = named_or("minecraft:emerald", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.gold_ingot = named_or("minecraft:gold_ingot", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.iron_ingot = named_or("minecraft:iron_ingot", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.lapis_lazuli = named_or("minecraft:lapis_lazuli", item::ITEM_REDSTONE);
    g_struct_loot_ids.redstone = named_or("minecraft:redstone", item::ITEM_REDSTONE);
    g_struct_loot_ids.coal = named_or("minecraft:coal", item::ITEM_COAL);
    g_struct_loot_ids.golden_apple = named_or("minecraft:golden_apple", item::ITEM_APPLE);
    g_struct_loot_ids.enchanted_golden_apple = named_or("minecraft:enchanted_golden_apple", item::ITEM_APPLE);
    g_struct_loot_ids.saddle = named_or("minecraft:saddle", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.iron_horse_armor = named_or("minecraft:iron_horse_armor", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.golden_horse_armor = named_or("minecraft:golden_horse_armor", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.diamond_horse_armor = named_or("minecraft:diamond_horse_armor", item::ITEM_DIAMOND);
    g_struct_loot_ids.bone = named_or("minecraft:bone", item::ITEM_STICK);
    g_struct_loot_ids.rotten_flesh = named_or("minecraft:rotten_flesh", item::ITEM_BREAD);
    g_struct_loot_ids.gunpowder = named_or("minecraft:gunpowder", item::ITEM_COAL);
    g_struct_loot_ids.sand = named_or("minecraft:sand", item::ITEM_SAND);
    g_struct_loot_ids.string = named_or("minecraft:string", item::ITEM_STICK);
    g_struct_loot_ids.spider_eye = named_or("minecraft:spider_eye", item::ITEM_APPLE);
    g_struct_loot_ids.bamboo = named_or("minecraft:bamboo", item::ITEM_STICK);
    g_struct_loot_ids.bread = named_or("minecraft:bread", item::ITEM_BREAD);
    g_struct_loot_ids.apple = named_or("minecraft:apple", item::ITEM_APPLE);
    g_struct_loot_ids.wheat = named_or("minecraft:wheat", item::ITEM_WHEAT);
    g_struct_loot_ids.potato = named_or("minecraft:potato", item::ITEM_APPLE);
    g_struct_loot_ids.oak_sapling = named_or("minecraft:oak_sapling", item::ITEM_OAK_LOG);
    g_struct_loot_ids.oak_log = named_or("minecraft:oak_log", item::ITEM_OAK_LOG);
    g_struct_loot_ids.bucket = named_or("minecraft:bucket", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.name_tag = named_or("minecraft:name_tag", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.rail = named_or("minecraft:rail", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.torch = named_or("minecraft:torch", item::ITEM_COAL);
    g_struct_loot_ids.melon_seeds = named_or("minecraft:melon_seeds", item::ITEM_WHEAT);
    g_struct_loot_ids.pumpkin_seeds = named_or("minecraft:pumpkin_seeds", item::ITEM_WHEAT);
    g_struct_loot_ids.ender_pearl = named_or("minecraft:ender_pearl", item::ITEM_DIAMOND);
    g_struct_loot_ids.iron_pickaxe = named_or("minecraft:iron_pickaxe", item::ITEM_IRON_PICKAXE);
    g_struct_loot_ids.iron_sword = named_or("minecraft:iron_sword", item::ITEM_IRON_SWORD);
    g_struct_loot_ids.compass = named_or("minecraft:compass", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.book = named_or("minecraft:book", item::ITEM_STICK);
    g_struct_loot_ids.paper = named_or("minecraft:paper", item::ITEM_STICK);
    g_struct_loot_ids.golden_sword = named_or("minecraft:golden_sword", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.flint_and_steel = named_or("minecraft:flint_and_steel", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.nether_wart = named_or("minecraft:nether_wart", item::ITEM_REDSTONE);
    g_struct_loot_ids.obsidian = named_or("minecraft:obsidian", item::ITEM_COAL);
    g_struct_loot_ids.netherite_scrap = named_or("minecraft:netherite_scrap", item::ITEM_DIAMOND);
    g_struct_loot_ids.ancient_debris = named_or("minecraft:ancient_debris", item::ITEM_DIAMOND);
    g_struct_loot_ids.gilded_blackstone = named_or("minecraft:gilded_blackstone", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.crying_obsidian = named_or("minecraft:crying_obsidian", item::ITEM_COAL);
    g_struct_loot_ids.golden_carrot = named_or("minecraft:golden_carrot", item::ITEM_APPLE);
    g_struct_loot_ids.crossbow = named_or("minecraft:crossbow", item::ITEM_IRON_SWORD);
    g_struct_loot_ids.magma_cream = named_or("minecraft:magma_cream", item::ITEM_COAL);
    g_struct_loot_ids.beetroot_seeds = named_or("minecraft:beetroot_seeds", item::ITEM_WHEAT);
    g_struct_loot_ids.diamond_sword = named_or("minecraft:diamond_sword", item::ITEM_DIAMOND);
    g_struct_loot_ids.diamond_pickaxe = named_or("minecraft:diamond_pickaxe", item::ITEM_DIAMOND);
    g_struct_loot_ids.diamond_chestplate = named_or("minecraft:diamond_chestplate", item::ITEM_DIAMOND_CHESTPLATE);
    g_struct_loot_ids.diamond_helmet = named_or("minecraft:diamond_helmet", item::ITEM_DIAMOND_HELMET);
    g_struct_loot_ids.echo_shard = named_or("minecraft:echo_shard", item::ITEM_DIAMOND);
    g_struct_loot_ids.amethyst_shard = named_or("minecraft:amethyst_shard", item::ITEM_DIAMOND);
    g_struct_loot_ids.experience_bottle = named_or("minecraft:experience_bottle", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.glow_berries = named_or("minecraft:glow_berries", item::ITEM_APPLE);
    g_struct_loot_ids.sculk_catalyst = named_or("minecraft:sculk_catalyst", item::ITEM_COAL);
    g_struct_loot_ids.trial_key = named_or("minecraft:trial_key", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.ominous_trial_key = named_or("minecraft:ominous_trial_key", item::ITEM_DIAMOND);
    g_struct_loot_ids.breeze_rod = named_or("minecraft:breeze_rod", item::ITEM_STICK);
    g_struct_loot_ids.wind_charge = named_or("minecraft:wind_charge", item::ITEM_COAL);
    g_struct_loot_ids.cooked_beef = named_or("minecraft:cooked_beef", item::ITEM_BREAD);
    g_struct_loot_ids.arrow = named_or("minecraft:arrow", item::ITEM_STICK);
    g_struct_loot_ids.honey_bottle = named_or("minecraft:honey_bottle", item::ITEM_APPLE);
    g_struct_loot_ids.iron_nugget = named_or("minecraft:iron_nugget", item::ITEM_IRON_INGOT);
    g_struct_loot_ids.gold_nugget = named_or("minecraft:gold_nugget", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.clock = named_or("minecraft:clock", item::ITEM_GOLD_INGOT);
    g_struct_loot_ids.moss_block = named_or("minecraft:moss_block", item::ITEM_OAK_LOG);
    g_struct_loot_ids.init = true;
}

fn roll_structure_loot_item(kind: i32, state: u64&) -> item::ItemStack {
    ensure_struct_loot_ids();
    let ids = g_struct_loot_ids;

    if kind == STRUCT_CHEST_DESERT_PYRAMID {
        let r = loot_rng_range(state, 0, 207);
        if r < 5 { return loot_make_stack_id(ids.diamond, loot_rng_range(state, 1, 3)); }
        if r < 10 { return loot_make_stack_id(ids.emerald, loot_rng_range(state, 1, 3)); }
        if r < 25 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 2, 7)); }
        if r < 40 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 1, 5)); }
        if r < 50 { return loot_make_stack_id(ids.golden_apple, 1); }
        if r < 52 { return loot_make_stack_id(ids.enchanted_golden_apple, 1); }
        if r < 62 { return loot_make_stack_id(ids.saddle, 1); }
        if r < 70 { return loot_make_stack_id(ids.iron_horse_armor, 1); }
        if r < 75 { return loot_make_stack_id(ids.golden_horse_armor, 1); }
        if r < 78 { return loot_make_stack_id(ids.diamond_horse_armor, 1); }
        if r < 103 { return loot_make_stack_id(ids.bone, loot_rng_range(state, 4, 6)); }
        if r < 128 { return loot_make_stack_id(ids.rotten_flesh, loot_rng_range(state, 3, 7)); }
        if r < 148 { return loot_make_stack_id(ids.gunpowder, loot_rng_range(state, 1, 8)); }
        if r < 168 { return loot_make_stack_id(ids.sand, loot_rng_range(state, 1, 8)); }
        if r < 188 { return loot_make_stack_id(ids.string, loot_rng_range(state, 1, 8)); }
        return loot_make_stack_id(ids.spider_eye, loot_rng_range(state, 1, 3));
    }
    if kind == STRUCT_CHEST_JUNGLE_TEMPLE {
        let r = loot_rng_range(state, 0, 141);
        if r < 6 { return loot_make_stack_id(ids.diamond, loot_rng_range(state, 1, 3)); }
        if r < 12 { return loot_make_stack_id(ids.emerald, loot_rng_range(state, 1, 3)); }
        if r < 30 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 2, 7)); }
        if r < 48 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 1, 5)); }
        if r < 73 { return loot_make_stack_id(ids.bamboo, loot_rng_range(state, 1, 3)); }
        if r < 98 { return loot_make_stack_id(ids.bone, loot_rng_range(state, 4, 6)); }
        if r < 123 { return loot_make_stack_id(ids.rotten_flesh, loot_rng_range(state, 3, 7)); }
        if r < 131 { return loot_make_stack_id(ids.saddle, 1); }
        if r < 136 { return loot_make_stack_id(ids.iron_horse_armor, 1); }
        if r < 140 { return loot_make_stack_id(ids.golden_horse_armor, 1); }
        return loot_make_stack_id(ids.diamond_horse_armor, 1);
    }
    if kind == STRUCT_CHEST_VILLAGE {
        let r = loot_rng_range(state, 0, 129);
        if r < 25 { return loot_make_stack_id(ids.bread, loot_rng_range(state, 1, 4)); }
        if r < 45 { return loot_make_stack_id(ids.apple, loot_rng_range(state, 1, 5)); }
        if r < 53 { return loot_make_stack_id(ids.emerald, loot_rng_range(state, 1, 4)); }
        if r < 73 { return loot_make_stack_id(ids.wheat, loot_rng_range(state, 1, 7)); }
        if r < 93 { return loot_make_stack_id(ids.potato, loot_rng_range(state, 1, 7)); }
        if r < 105 { return loot_make_stack_id(ids.oak_sapling, loot_rng_range(state, 1, 3)); }
        if r < 115 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 1, 5)); }
        return loot_make_stack_id(ids.oak_log, loot_rng_range(state, 1, 5));
    }
    if kind == STRUCT_CHEST_MINESHAFT {
        let r = loot_rng_range(state, 0, 169);
        if r < 6 { return loot_make_stack_id(ids.diamond, loot_rng_range(state, 1, 2)); }
        if r < 20 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 1, 5)); }
        if r < 30 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 1, 3)); }
        if r < 44 { return loot_make_stack_id(ids.redstone, loot_rng_range(state, 4, 9)); }
        if r < 56 { return loot_make_stack_id(ids.lapis_lazuli, loot_rng_range(state, 4, 9)); }
        if r < 76 { return loot_make_stack_id(ids.coal, loot_rng_range(state, 3, 8)); }
        if r < 100 { return loot_make_stack_id(ids.rail, loot_rng_range(state, 4, 8)); }
        if r < 120 { return loot_make_stack_id(ids.torch, loot_rng_range(state, 1, 16)); }
        if r < 134 { return loot_make_stack_id(ids.bread, loot_rng_range(state, 1, 3)); }
        if r < 146 { return loot_make_stack_id(ids.melon_seeds, loot_rng_range(state, 2, 4)); }
        if r < 156 { return loot_make_stack_id(ids.pumpkin_seeds, loot_rng_range(state, 2, 4)); }
        if r < 163 { return loot_make_stack_id(ids.golden_apple, 1); }
        if r < 165 { return loot_make_stack_id(ids.enchanted_golden_apple, 1); }
        return loot_make_stack_id(ids.name_tag, 1);
    }
    if kind == STRUCT_CHEST_STRONGHOLD {
        let r = loot_rng_range(state, 0, 149);
        if r < 14 { return loot_make_stack_id(ids.ender_pearl, 1); }
        if r < 20 { return loot_make_stack_id(ids.diamond, loot_rng_range(state, 1, 3)); }
        if r < 40 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 1, 5)); }
        if r < 52 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 1, 3)); }
        if r < 72 { return loot_make_stack_id(ids.bread, loot_rng_range(state, 1, 3)); }
        if r < 90 { return loot_make_stack_id(ids.apple, loot_rng_range(state, 1, 3)); }
        if r < 102 { return loot_make_stack_id(ids.iron_pickaxe, 1); }
        if r < 112 { return loot_make_stack_id(ids.iron_sword, 1); }
        if r < 124 { return loot_make_stack_id(ids.book, loot_rng_range(state, 1, 3)); }
        if r < 136 { return loot_make_stack_id(ids.paper, loot_rng_range(state, 2, 7)); }
        if r < 144 { return loot_make_stack_id(ids.compass, 1); }
        return loot_make_stack_id(ids.golden_apple, 1);
    }
    if kind == STRUCT_CHEST_NETHER_FORTRESS {
        let r = loot_rng_range(state, 0, 129);
        if r < 10 { return loot_make_stack_id(ids.diamond, loot_rng_range(state, 1, 3)); }
        if r < 25 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 1, 5)); }
        if r < 45 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 1, 3)); }
        if r < 60 { return loot_make_stack_id(ids.golden_sword, 1); }
        if r < 72 { return loot_make_stack_id(ids.flint_and_steel, 1); }
        if r < 90 { return loot_make_stack_id(ids.nether_wart, loot_rng_range(state, 3, 7)); }
        if r < 104 { return loot_make_stack_id(ids.saddle, 1); }
        if r < 112 { return loot_make_stack_id(ids.iron_horse_armor, 1); }
        if r < 118 { return loot_make_stack_id(ids.golden_horse_armor, 1); }
        if r < 122 { return loot_make_stack_id(ids.diamond_horse_armor, 1); }
        return loot_make_stack_id(ids.obsidian, loot_rng_range(state, 2, 4));
    }
    if kind == STRUCT_CHEST_BASTION {
        let r = loot_rng_range(state, 0, 149);
        if r < 6 { return loot_make_stack_id(ids.netherite_scrap, 1); }
        if r < 10 { return loot_make_stack_id(ids.ancient_debris, 1); }
        if r < 30 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 2, 8)); }
        if r < 48 { return loot_make_stack_id(ids.gilded_blackstone, loot_rng_range(state, 4, 12)); }
        if r < 64 { return loot_make_stack_id(ids.crying_obsidian, loot_rng_range(state, 1, 5)); }
        if r < 80 { return loot_make_stack_id(ids.golden_carrot, loot_rng_range(state, 4, 12)); }
        if r < 92 { return loot_make_stack_id(ids.golden_apple, 1); }
        if r < 104 { return loot_make_stack_id(ids.crossbow, 1); }
        if r < 120 { return loot_make_stack_id(ids.magma_cream, loot_rng_range(state, 2, 6)); }
        if r < 135 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 2, 6)); }
        return loot_make_stack_id(ids.string, loot_rng_range(state, 4, 8));
    }
    if kind == STRUCT_CHEST_END_CITY {
        let r = loot_rng_range(state, 0, 139);
        if r < 14 { return loot_make_stack_id(ids.diamond, loot_rng_range(state, 2, 7)); }
        if r < 34 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 4, 8)); }
        if r < 54 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 2, 7)); }
        if r < 68 { return loot_make_stack_id(ids.emerald, loot_rng_range(state, 2, 6)); }
        if r < 82 { return loot_make_stack_id(ids.beetroot_seeds, loot_rng_range(state, 1, 10)); }
        if r < 94 { return loot_make_stack_id(ids.saddle, 1); }
        if r < 104 { return loot_make_stack_id(ids.diamond_sword, 1); }
        if r < 114 { return loot_make_stack_id(ids.diamond_pickaxe, 1); }
        if r < 124 { return loot_make_stack_id(ids.diamond_chestplate, 1); }
        if r < 132 { return loot_make_stack_id(ids.diamond_helmet, 1); }
        return loot_make_stack_id(ids.diamond_horse_armor, 1);
    }
    if kind == STRUCT_CHEST_ANCIENT_CITY {
        let r = loot_rng_range(state, 0, 149);
        if r < 16 { return loot_make_stack_id(ids.echo_shard, loot_rng_range(state, 1, 3)); }
        if r < 22 { return loot_make_stack_id(ids.enchanted_golden_apple, 1); }
        if r < 40 { return loot_make_stack_id(ids.amethyst_shard, loot_rng_range(state, 1, 15)); }
        if r < 60 { return loot_make_stack_id(ids.experience_bottle, loot_rng_range(state, 1, 3)); }
        if r < 82 { return loot_make_stack_id(ids.glow_berries, loot_rng_range(state, 1, 15)); }
        if r < 96 { return loot_make_stack_id(ids.sculk_catalyst, loot_rng_range(state, 1, 2)); }
        if r < 116 { return loot_make_stack_id(ids.coal, loot_rng_range(state, 6, 15)); }
        if r < 134 { return loot_make_stack_id(ids.bone, loot_rng_range(state, 1, 15)); }
        return loot_make_stack_id(ids.diamond, loot_rng_range(state, 1, 3));
    }
    if kind == STRUCT_CHEST_TRIAL_CHAMBER {
        let r = loot_rng_range(state, 0, 149);
        if r < 16 { return loot_make_stack_id(ids.trial_key, 1); }
        if r < 24 { return loot_make_stack_id(ids.ominous_trial_key, 1); }
        if r < 40 { return loot_make_stack_id(ids.breeze_rod, loot_rng_range(state, 1, 3)); }
        if r < 60 { return loot_make_stack_id(ids.wind_charge, loot_rng_range(state, 4, 12)); }
        if r < 80 { return loot_make_stack_id(ids.emerald, loot_rng_range(state, 2, 6)); }
        if r < 92 { return loot_make_stack_id(ids.diamond, loot_rng_range(state, 1, 3)); }
        if r < 108 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 2, 5)); }
        if r < 118 { return loot_make_stack_id(ids.golden_apple, 1); }
        if r < 130 { return loot_make_stack_id(ids.cooked_beef, loot_rng_range(state, 2, 5)); }
        if r < 140 { return loot_make_stack_id(ids.arrow, loot_rng_range(state, 4, 12)); }
        return loot_make_stack_id(ids.honey_bottle, loot_rng_range(state, 1, 2));
    }
    if kind == STRUCT_CHEST_SHIPWRECK {
        let r = loot_rng_range(state, 0, 159);
        if r < 12 { return loot_make_stack_id(ids.emerald, loot_rng_range(state, 1, 5)); }
        if r < 18 { return loot_make_stack_id(ids.diamond, 1); }
        if r < 34 { return loot_make_stack_id(ids.lapis_lazuli, loot_rng_range(state, 1, 10)); }
        if r < 54 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 1, 5)); }
        if r < 72 { return loot_make_stack_id(ids.iron_nugget, loot_rng_range(state, 1, 10)); }
        if r < 86 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 1, 5)); }
        if r < 102 { return loot_make_stack_id(ids.gold_nugget, loot_rng_range(state, 1, 10)); }
        if r < 120 { return loot_make_stack_id(ids.paper, loot_rng_range(state, 1, 10)); }
        if r < 132 { return loot_make_stack_id(ids.compass, 1); }
        if r < 142 { return loot_make_stack_id(ids.clock, 1); }
        if r < 152 { return loot_make_stack_id(ids.coal, loot_rng_range(state, 2, 8)); }
        return loot_make_stack_id(ids.moss_block, loot_rng_range(state, 1, 4));
    }
    // STRUCT_CHEST_DUNGEON (3) / generic structure fallback
    let r = loot_rng_range(state, 0, 185);
    if r < 15 { return loot_make_stack_id(ids.iron_ingot, loot_rng_range(state, 1, 4)); }
    if r < 25 { return loot_make_stack_id(ids.gold_ingot, loot_rng_range(state, 1, 4)); }
    if r < 40 { return loot_make_stack_id(ids.redstone, loot_rng_range(state, 1, 4)); }
    if r < 58 { return loot_make_stack_id(ids.coal, loot_rng_range(state, 1, 4)); }
    if r < 76 { return loot_make_stack_id(ids.bread, loot_rng_range(state, 1, 2)); }
    if r < 82 { return loot_make_stack_id(ids.golden_apple, 1); }
    if r < 102 { return loot_make_stack_id(ids.bone, loot_rng_range(state, 1, 8)); }
    if r < 122 { return loot_make_stack_id(ids.string, loot_rng_range(state, 1, 8)); }
    if r < 142 { return loot_make_stack_id(ids.gunpowder, loot_rng_range(state, 1, 8)); }
    if r < 160 { return loot_make_stack_id(ids.wheat, loot_rng_range(state, 1, 4)); }
    if r < 170 { return loot_make_stack_id(ids.bucket, 1); }
    if r < 178 { return loot_make_stack_id(ids.saddle, 1); }
    return loot_make_stack_id(ids.name_tag, 1);
}

// Deterministically populate 4-9 vanilla loot stacks into random distinct slots of a structure chest.
fn populate_structure_chest_loot(c: ChestData&, kind: i32, seed: u64) {
    var rng_state = loot_rng_seed_dim(seed, c.dim, c.x, c.y, c.z);
    let num_stacks = loot_rng_range(rng_state, 4, 9);
    var slot_order: i32[27] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8,
        9, 10, 11, 12, 13, 14, 15, 16, 17,
        18, 19, 20, 21, 22, 23, 24, 25, 26,
    ];
    for i in num_stacks {
        let j = loot_rng_range(rng_state, i, 26);
        let tmp = slot_order[i];
        slot_order[i] = slot_order[j];
        slot_order[j] = tmp;
        let st = roll_structure_loot_item(kind, rng_state);
        if !item::is_empty(st) {
            c.slots[slot_order[i]] = st;
        }
    }
}

// --- Furnace / Blast Furnace / Smoker helpers --------------------------------------
