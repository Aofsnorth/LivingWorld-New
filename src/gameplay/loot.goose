// Vanilla 26.3 block (all 1,124 entries + shears) & mob (all 28 species) loot evaluator.
// Supports Silk Touch, Fortune, Shears, exclusive pools, and multi-drop rolling.
//
// Public invariants:
// - Deterministic given caller RNG state; backed by generated `lw_block_table_26_3.c` tables.
// - Drop probabilities use basis points (`LOOT_BPS_SCALE = 10000` == 100%); Fortune modes are classified in `[0..5]`.
namespace loot;

import std;
import gameplay.blocks;
import gameplay.item;
import gameplay.enchant;

struct LootDrop {
    stack: item::ItemStack,
    xp:    i32 = 0,
}

// Native 26.3 block & mob loot tables (src/native/data/lw_block_table_26_3.c)
extern fn c_block_table_count() -> i32 = "lw_loot_block_table_count";
extern fn c_mob_table_count() -> i32 = "lw_loot_mob_table_count";
extern fn c_block_self_item(block_sid: u16) -> u16 = "lw_loot_block_self_item";
extern fn c_block_xp_flags(block_sid: u16) -> u16 = "lw_loot_block_xp_flags";
extern fn c_block_entry_count(block_sid: u16, with_shears: bool) -> i32 = "lw_loot_block_entry_count";
extern fn c_block_entry_packed(block_sid: u16, with_shears: bool, idx: i32) -> u64 = "lw_loot_block_entry_packed";
extern fn c_mob_kind_from_name(name: const u8[:]) -> i32 = "lw_loot_mob_kind_from_name";
extern fn c_mob_entry_count(kind_id: u8) -> i32 = "lw_loot_mob_entry_count";
extern fn c_mob_entry_packed(kind_id: u8, idx: i32) -> u64 = "lw_loot_mob_entry_packed";
extern fn c_mob_xp(kind_id: u8) -> i32 = "lw_loot_mob_xp";

const LOOT_FLAG_EXCLUSIVE:   u8  = 1 << 0;
const LOOT_FLAG_FORTUNE:     u8  = 1 << 1;
const LOOT_FLAG_SILK_TOUCH:  u8  = 1 << 2;
const LOOT_FLAG_CLUSTER1:    u8  = 1 << 3;
const LOOT_BPS_SCALE:        i32 = 10000;
const GRAVEL_FLINT_BASE_BPS: i32 = 1000;

// Hoisted non-aliasing scratch buffers to avoid per-block-break and per-mob-kill heap allocations.
var g_single_drop_buf:   item::ItemStack[>..] = [];
var g_mob_raw_drops_buf: item::ItemStack[>..] = [];

// Lazily cached item and block default-state IDs to avoid repeated per-drop / per-kill string lookups.
var g_loot_ids_init:              bool = false;
var g_item_snow_block:            u16  = 0;
var g_item_snow:                  u16  = 0;
var g_item_snowball:              u16  = 0;
var g_item_bee_nest:              u16  = 0;
var g_blk_bee_nest:               u16  = 0;
var g_blk_redstone_ore:           u16  = 0;
var g_blk_deepslate_redstone_ore: u16  = 0;
var g_blk_glowstone:              u16  = 0;
var g_blk_sea_lantern:            u16  = 0;
var g_blk_melon:                  u16  = 0;
var g_blk_short_grass:            u16  = 0;
var g_blk_tall_grass:             u16  = 0;
var g_blk_fern:                   u16  = 0;
var g_blk_large_fern:             u16  = 0;
var g_blk_spawner:                u16  = 0;
var g_blk_gilded_blackstone:      u16  = 0;
var g_blk_twisting_vines:         u16  = 0;
var g_blk_twisting_vines_plant:   u16  = 0;
var g_blk_weeping_vines:          u16  = 0;
var g_blk_weeping_vines_plant:    u16  = 0;
var g_blk_amethyst_cluster:       u16  = 0;
var g_item_amethyst_shard:        u16  = 0;
var g_blk_cobweb:                 u16  = 0;
var g_item_string:                u16  = 0;
var g_item_white_wool:            u16  = 0;
var g_item_iron_ingot:            u16  = 0;
var g_item_carrot:                u16  = 0;
var g_item_copper_ingot:          u16  = 0;
var g_item_phantom_membrane:      u16  = 0;
var g_item_beef:                  u16  = 0;
var g_item_cooked_beef:           u16  = 0;
var g_item_porkchop:              u16  = 0;
var g_item_cooked_porkchop:       u16  = 0;
var g_item_mutton:                u16  = 0;
var g_item_cooked_mutton:         u16  = 0;
var g_item_chicken:               u16  = 0;
var g_item_cooked_chicken:        u16  = 0;
var g_item_rabbit:                u16  = 0;
var g_item_cooked_rabbit:         u16  = 0;
var g_item_cod:                   u16  = 0;
var g_item_cooked_cod:            u16  = 0;
var g_item_salmon:                u16  = 0;
var g_item_cooked_salmon:         u16  = 0;
var g_item_potato:                u16  = 0;
var g_item_baked_potato:          u16  = 0;
var g_item_blaze_rod:             u16  = 0;
var g_item_spider_eye:            u16  = 0;
var g_item_rabbit_foot:           u16  = 0;
var g_item_wither_skeleton_skull: u16  = 0;

fn ensure_loot_ids() {
    if g_loot_ids_init { return; }
    g_item_snow_block = item::id_by_name("minecraft:snow_block");
    g_item_snow = item::id_by_name("minecraft:snow");
    g_item_snowball = item::id_by_name("minecraft:snowball");
    g_item_bee_nest = item::id_by_name("minecraft:bee_nest");
    g_blk_bee_nest = blocks::id_by_name("minecraft:bee_nest");
    g_blk_redstone_ore = blocks::id_by_name("minecraft:redstone_ore");
    g_blk_deepslate_redstone_ore = blocks::id_by_name("minecraft:deepslate_redstone_ore");
    g_blk_glowstone = blocks::id_by_name("minecraft:glowstone");
    g_blk_sea_lantern = blocks::id_by_name("minecraft:sea_lantern");
    g_blk_melon = blocks::id_by_name("minecraft:melon");
    g_blk_short_grass = blocks::id_by_name("minecraft:short_grass");
    g_blk_tall_grass = blocks::id_by_name("minecraft:tall_grass");
    g_blk_fern = blocks::id_by_name("minecraft:fern");
    g_blk_large_fern = blocks::id_by_name("minecraft:large_fern");
    g_item_beef = item::id_by_name("minecraft:beef");
    g_item_cooked_beef = item::id_by_name("minecraft:cooked_beef");
    g_item_porkchop = item::id_by_name("minecraft:porkchop");
    g_item_cooked_porkchop = item::id_by_name("minecraft:cooked_porkchop");
    g_item_mutton = item::id_by_name("minecraft:mutton");
    g_item_cooked_mutton = item::id_by_name("minecraft:cooked_mutton");
    g_item_chicken = item::id_by_name("minecraft:chicken");
    g_item_cooked_chicken = item::id_by_name("minecraft:cooked_chicken");
    g_item_rabbit = item::id_by_name("minecraft:rabbit");
    g_item_cooked_rabbit = item::id_by_name("minecraft:cooked_rabbit");
    g_item_cod = item::id_by_name("minecraft:cod");
    g_item_cooked_cod = item::id_by_name("minecraft:cooked_cod");
    g_item_salmon = item::id_by_name("minecraft:salmon");
    g_item_cooked_salmon = item::id_by_name("minecraft:cooked_salmon");
    g_item_potato = item::id_by_name("minecraft:potato");
    g_item_baked_potato = item::id_by_name("minecraft:baked_potato");
    g_item_blaze_rod = item::id_by_name("minecraft:blaze_rod");
    g_item_spider_eye = item::id_by_name("minecraft:spider_eye");
    g_item_rabbit_foot = item::id_by_name("minecraft:rabbit_foot");
    g_item_wither_skeleton_skull = item::id_by_name("minecraft:wither_skeleton_skull");
    g_blk_spawner = blocks::id_by_name("minecraft:spawner");
    g_blk_gilded_blackstone = blocks::id_by_name("minecraft:gilded_blackstone");
    g_blk_twisting_vines = blocks::id_by_name("minecraft:twisting_vines");
    g_blk_twisting_vines_plant = blocks::id_by_name("minecraft:twisting_vines_plant");
    g_blk_weeping_vines = blocks::id_by_name("minecraft:weeping_vines");
    g_blk_weeping_vines_plant = blocks::id_by_name("minecraft:weeping_vines_plant");
    g_blk_amethyst_cluster = blocks::id_by_name("minecraft:amethyst_cluster");
    g_item_amethyst_shard = item::id_by_name("minecraft:amethyst_shard");
    g_item_white_wool = item::id_by_name("minecraft:white_wool");
    g_item_iron_ingot = item::id_by_name("minecraft:iron_ingot");
    g_item_carrot = item::id_by_name("minecraft:carrot");
    g_item_copper_ingot = item::id_by_name("minecraft:copper_ingot");
    g_item_phantom_membrane = item::id_by_name("minecraft:phantom_membrane");
    g_blk_cobweb = blocks::id_by_name("minecraft:cobweb");
    g_item_string = item::id_by_name("minecraft:string");
    g_loot_ids_init = true;
}

fn block_table_count() -> i32 { return c_block_table_count(); }
fn mob_table_count() -> i32 { return c_mob_table_count(); }
fn mob_kind_from_name(name: const u8[:]) -> i32 { return c_mob_kind_from_name(name); }

// Vanilla Java leaf drop probability scaling under Fortune I / II / III+ (basis points, 10000 = 100%).
fn leaf_fortune_chance_bps(base_bps: i32, fortune_level: i32) -> i32 {
    if fortune_level <= 0 { return base_bps; }
    if base_bps == 500 {
        // Normal saplings & azalea: 5% -> 6.25% -> 8.33% -> 10%
        if fortune_level == 1 { return 625; }
        if fortune_level == 2 { return 833; }
        return 1000;
    }
    if base_bps == 250 {
        // Jungle sapling: 2.5% -> 2.78% -> 3.125% -> 4.17%
        if fortune_level == 1 { return 278; }
        if fortune_level == 2 { return 313; }
        return 417;
    }
    if base_bps == 200 {
        // Stick: 2% -> 2.22% -> 2.5% -> 3.33%
        if fortune_level == 1 { return 222; }
        if fortune_level == 2 { return 250; }
        return 333;
    }
    if base_bps == 50 {
        // Apple (oak & dark_oak): 0.5% -> 0.556% -> 0.625% -> 0.833%
        if fortune_level == 1 { return 56; }
        if fortune_level == 2 { return 63; }
        return 83;
    }
    return base_bps;
}

// Vanilla Java gravel flint drop probability under Fortune 0 / I / II / III+ (basis points, 10000 = 100%).
fn gravel_flint_chance_bps(fortune_level: i32) -> i32 {
    if fortune_level <= 0 { return GRAVEL_FLINT_BASE_BPS; }
    if fortune_level == 1 { return 1429; }
    if fortune_level == 2 { return 2500; }
    return LOOT_BPS_SCALE;
}

// Vanilla Java twisting/weeping vines drop probability under Fortune 0 / I / II / III+ (basis points).
fn vine_fortune_chance_bps(fortune_level: i32) -> i32 {
    if fortune_level <= 0 { return 3300; }
    if fortune_level == 1 { return 5500; }
    if fortune_level == 2 { return 7700; }
    return LOOT_BPS_SCALE;
}

// Returns vanilla Fortune mode for blocks that do not use the standard ore_drops multiplier:
// 0 = standard ore_drops multiplier (coal/copper/iron/gold/diamond/emerald/lapis/quartz/nether_gold)
// 1 = uniform bonus +[0..L], no cap (redstone_ore, deepslate_redstone_ore)
// 2 = uniform bonus +[0..L], capped at 4 (glowstone)
// 3 = uniform bonus +[0..L], capped at 5 (sea_lantern)
// 4 = uniform bonus +[0..L], capped at 9 (melon)
// 5 = uniform bonus +[0..2*L] on seed drop (short_grass, tall_grass, fern, large_fern)
fn block_fortune_mode(block_id: u16) -> u8 {
    let def_id = blocks::default_state_id(block_id);
    if def_id == blocks::AIR { return 0; }
    ensure_loot_ids();
    if def_id == g_blk_redstone_ore || def_id == g_blk_deepslate_redstone_ore { return 1; }
    if def_id == g_blk_glowstone { return 2; }
    if def_id == g_blk_sea_lantern { return 3; }
    if def_id == g_blk_melon { return 4; }
    if def_id == g_blk_short_grass
        || def_id == g_blk_tall_grass
        || def_id == g_blk_fern
        || def_id == g_blk_large_fern {
        return 5;
    }
    return 0;
}

fn push_split_stacks(out_drops: item::ItemStack[>..]&, item_id: u16, qty: i32) {
    if qty <= 0 || item_id == item::ITEM_AIR { return; }
    let max_st = item::max_stack(item_id) as i32;
    let cap = if max_st > 0 { max_st } else { 64 };
    var rem = qty;
    while rem > 0 {
        let take = if rem > cap { cap } else { rem };
        out_drops.push(item::ItemStack { item_id: item_id, count: take as u8 });
        rem -= take;
    }
}

fn eval_block_loot_with_tool(
    block_id:      u16,
    with_shears:   bool,
    silk_touch:    bool,
    fortune_level: i32,
    r:             rng&,
    out_drops:     item::ItemStack[>..]&,
) -> i32 {
    if blocks::is_air_like(block_id) || blocks::hardness(block_id) < 0.0 {
        return 0;
    }

    // Double slabs (type=double) always drop 2 single slabs in Vanilla (with or without Silk Touch).
    if blocks::is_double_slab(block_id) {
        let self_item = c_block_self_item(block_id);
        if self_item != item::ITEM_AIR {
            out_drops.push(item::ItemStack { item_id: self_item, count: 2 });
            return 0;
        }
    }

    // Snow layers (layers=1..8, states blocks::SNOW..blocks::SNOW+7):
    // Without Silk Touch: drops `layers` snowballs; with Silk Touch: 8 layers -> 1 snow_block, else `layers` snow.
    if block_id >= blocks::SNOW && block_id < blocks::SNOW + 8 {
        ensure_loot_ids();
        let layers = ((block_id - blocks::SNOW) + 1) as i32;
        if silk_touch {
            if layers >= 8 {
                if g_item_snow_block != item::ITEM_AIR {
                    out_drops.push(item::ItemStack { item_id: g_item_snow_block, count: 1 });
                }
            } else {
                if g_item_snow != item::ITEM_AIR {
                    out_drops.push(item::ItemStack { item_id: g_item_snow, count: layers as u8 });
                }
            }
        } else {
            if g_item_snowball != item::ITEM_AIR {
                out_drops.push(item::ItemStack { item_id: g_item_snowball, count: layers as u8 });
            }
        }
        return 0;
    }

    // Bee Nest drops nothing without Silk Touch (vanilla 1:1); with Silk Touch drops 1 bee_nest.
    ensure_loot_ids();
    let def_id = blocks::default_state_id(block_id);
    if g_blk_bee_nest != blocks::AIR && def_id == g_blk_bee_nest {
        if silk_touch && g_item_bee_nest != item::ITEM_AIR {
            out_drops.push(item::ItemStack { item_id: g_item_bee_nest, count: 1 });
        }
        return 0;
    }

    // Monster Spawner drops 15 + rand(15) + rand(15) = 15..43 XP (exceeds 4-bit C table XP nibble).
    if g_blk_spawner != blocks::AIR && def_id == g_blk_spawner {
        return 15 + (r.rand_int(15) as i32) + (r.rand_int(15) as i32);
    }

    let xf = c_block_xp_flags(block_id);
    let min_xp = (xf & 0x0F) as i32;
    var max_xp = ((xf >> 4) & 0x0F) as i32;
    if max_xp < min_xp { max_xp = min_xp; }
    let lflags = ((xf >> 8) & 0xFF) as u8;

    // Silk Touch yields the block itself (when it has a corresponding item) and 0 XP.
    if silk_touch && (lflags & LOOT_FLAG_SILK_TOUCH) != 0 {
        let self_item = c_block_self_item(block_id);
        if self_item != item::ITEM_AIR {
            out_drops.push(item::ItemStack { item_id: self_item, count: 1 });
            return 0;
        }
    }

    let cnt = c_block_entry_count(block_id, with_shears);
    let exclusive = (lflags & LOOT_FLAG_EXCLUSIVE) != 0;
    let clamped_fortune = if fortune_level > 255 { 255 } else if fortune_level < 0 { 0 } else { fortune_level };
    let fortune_ok = !with_shears && !silk_touch && clamped_fortune > 0 && (lflags & LOOT_FLAG_FORTUNE) != 0;
    let leaf_fortune = !with_shears && !silk_touch && clamped_fortune > 0 && blocks::is_leaves(block_id);
    let flint_or_gilded_fortune = !with_shears && !silk_touch && clamped_fortune > 0
        && (block_id == blocks::GRAVEL
            || (g_blk_gilded_blackstone != blocks::AIR && def_id == g_blk_gilded_blackstone));
    let vine_fortune = !with_shears && !silk_touch && clamped_fortune > 0
        && ((g_blk_twisting_vines != blocks::AIR && def_id == g_blk_twisting_vines)
            || (g_blk_twisting_vines_plant != blocks::AIR && def_id == g_blk_twisting_vines_plant)
            || (g_blk_weeping_vines != blocks::AIR && def_id == g_blk_weeping_vines)
            || (g_blk_weeping_vines_plant != blocks::AIR && def_id == g_blk_weeping_vines_plant));
    let fmode = if !with_shears && !silk_touch && clamped_fortune > 0 { block_fortune_mode(block_id) } else { 0 };
    let cluster1 = (lflags & LOOT_FLAG_CLUSTER1) != 0;

    for i in cnt {
        let packed = c_block_entry_packed(block_id, with_shears, i);
        let item_id = (packed & 0xFFFF) as u16;
        let min_c = ((packed >> 16) & 0xFF) as i32;
        let max_c = ((packed >> 24) & 0xFF) as i32;
        let base_chance_bps = ((packed >> 32) & 0xFFFF) as i32;
        if item_id == item::ITEM_AIR { continue; }
        let chance_bps = if leaf_fortune && base_chance_bps < 10000 {
            leaf_fortune_chance_bps(base_chance_bps, clamped_fortune)
        } else if flint_or_gilded_fortune && base_chance_bps == GRAVEL_FLINT_BASE_BPS {
            gravel_flint_chance_bps(clamped_fortune)
        } else if vine_fortune && base_chance_bps == 3300 {
            vine_fortune_chance_bps(clamped_fortune)
        } else {
            base_chance_bps
        };
        if chance_bps < 10000 {
            let roll = r.rand_int(10000) as i32;
            if roll >= chance_bps { continue; }
        }
        var qty = min_c;
        if max_c > min_c {
            qty += r.rand_int(max_c - min_c + 1) as i32;
        }
        if cluster1 { qty = 1; }
        if qty > 0 {
            if fmode == 5 {
                // Tall/short grass & fern: uniform_bonus_count(bonusMultiplier=2) on wheat_seeds
                qty += r.rand_int(clamped_fortune * 2 + 1) as i32;
            } else if fortune_ok {
                if fmode == 1 {
                    qty += enchant::fortune_uniform_bonus(clamped_fortune, r);
                } else if fmode == 2 {
                    qty += enchant::fortune_uniform_bonus(clamped_fortune, r);
                    if qty > 4 { qty = 4; }
                } else if fmode == 3 {
                    qty += enchant::fortune_uniform_bonus(clamped_fortune, r);
                    if qty > 5 { qty = 5; }
                } else if fmode == 4 {
                    qty += enchant::fortune_uniform_bonus(clamped_fortune, r);
                    if qty > 9 { qty = 9; }
                } else {
                    qty *= enchant::fortune_ore_multiplier(clamped_fortune, r);
                }
            }
        }
        if qty > 0 {
            push_split_stacks(out_drops, item_id, qty);
            if exclusive { break; }
        }
    }

    var xp: i32 = min_xp;
    if max_xp > min_xp {
        xp += r.rand_int(max_xp - min_xp + 1) as i32;
    }
    return xp;
}

// Evaluate vanilla block loot enforcing minimum tool kind & tier harvest requirements.
// Returns 0 XP and pushes no drops if the held tool cannot harvest the block.
fn eval_block_loot_harvested(
    block_id:      u16,
    tool:          blocks::ToolKind,
    tier:          u8,
    silk_touch:    bool,
    fortune_level: i32,
    r:             rng&,
    out_drops:     item::ItemStack[>..]&,
) -> i32 {
    ensure_loot_ids();
    let def_id = blocks::default_state_id(block_id);
    // Amethyst cluster: pickaxe yields 4 * fortune_ore_multiplier shards; non-pickaxe yields 2 (no Fortune).
    if g_blk_amethyst_cluster != blocks::AIR
        && def_id == g_blk_amethyst_cluster
        && !silk_touch
    {
        if g_item_amethyst_shard != item::ITEM_AIR {
            let is_pick = match tool { Pickaxe => true, _ => false };
            let clamped_fortune = if fortune_level > 255 { 255 } else if fortune_level < 0 { 0 } else { fortune_level };
            var qty: i32 = if is_pick { 4 } else { 2 };
            if is_pick && clamped_fortune > 0 {
                qty *= enchant::fortune_ore_multiplier(clamped_fortune, r);
            }
            push_split_stacks(out_drops, g_item_amethyst_shard, qty);
        }
        return 0;
    }
    // Cobweb with Sword yields 1 cobweb (Silk Touch) or 1 string (normal); Shears falls through to shear table.
    if g_blk_cobweb != blocks::AIR && def_id == g_blk_cobweb {
        let is_sword = match tool { Sword => true, _ => false };
        if is_sword {
            if silk_touch {
                let self_item = c_block_self_item(block_id);
                if self_item != item::ITEM_AIR {
                    out_drops.push(item::ItemStack { item_id: self_item, count: 1 });
                }
            } else if g_item_string != item::ITEM_AIR {
                out_drops.push(item::ItemStack { item_id: g_item_string, count: 1 });
            }
            return 0;
        }
    }
    if !blocks::can_harvest(block_id, tool, tier) {
        return 0;
    }
    let with_shears = match tool { Shears => true, _ => false };
    return eval_block_loot_with_tool(block_id, with_shears, silk_touch, fortune_level, r, out_drops);
}

// Evaluate natural leaf decay drops (identical to breaking leaves without shears or enchantments).
fn eval_leaf_decay_loot(block_id: u16, r: rng&, out_drops: item::ItemStack[>..]&) {
    if !blocks::is_leaves(block_id) { return; }
    let _ = eval_block_loot_with_tool(block_id, false, false, 0, r, out_drops);
}

fn eval_block_loot(block_id: u16, silk_touch: bool, fortune_level: i32, r: rng&) -> LootDrop {
    g_single_drop_buf.clear();
    let xp = eval_block_loot_with_tool(block_id, false, silk_touch, fortune_level, r, g_single_drop_buf);
    if g_single_drop_buf.len > 0 {
        return LootDrop { stack: g_single_drop_buf[0], xp: xp };
    }
    return LootDrop { stack: item::empty_stack(), xp: xp };
}

fn is_looting_exempt_mob_drop(kind_id: u8, item_id: u16) -> bool {
    // Iron golem (9) iron_ingot/poppy and sheep (2) white_wool are unaffected by Looting (vanilla 1:1).
    if kind_id == 9 { return true; }
    ensure_loot_ids();
    if kind_id == 2 && g_item_white_wool != item::ITEM_AIR && item_id == g_item_white_wool {
        return true;
    }
    return false;
}

fn eval_mob_loot_all_with_looting(
    kind_id:       u8,
    looting_level: i32,
    r:             rng&,
    out_drops:     item::ItemStack[>..]&,
) -> i32 {
    let clamped_looting = if looting_level > 255 { 255 } else if looting_level < 0 { 0 } else { looting_level };
    let cnt = c_mob_entry_count(kind_id);
    for i in cnt {
        let packed = c_mob_entry_packed(kind_id, i);
        let item_id = (packed & 0xFFFF) as u16;
        let min_c = ((packed >> 16) & 0xFF) as i32;
        let max_c = ((packed >> 24) & 0xFF) as i32;
        let chance_bps = ((packed >> 32) & 0xFFFF) as i32;
        if item_id == item::ITEM_AIR { continue; }
        // Mutually exclusive Looting modes: rare drops (< 3300 bps) scale drop chance,
        // while common/mid-chance drops (>= 3300 bps) scale drop count (no double-dip).
        let is_rare_drop = chance_bps < 3300;
        let eff_chance = if is_rare_drop {
            enchant::looting_rare_chance_bps(chance_bps, clamped_looting)
        } else {
            chance_bps
        };
        if eff_chance < 10000 {
            let roll = r.rand_int(10000) as i32;
            if roll >= eff_chance { continue; }
        }
        var qty = min_c;
        if max_c > min_c {
            qty += r.rand_int(max_c - min_c + 1) as i32;
        }
        if clamped_looting > 0 && !is_rare_drop && !is_looting_exempt_mob_drop(kind_id, item_id) {
            qty += enchant::looting_bonus_count(clamped_looting, r);
        }
        push_split_stacks(out_drops, item_id, qty);
    }
    return c_mob_xp(kind_id);
}

fn eval_mob_loot_all(kind_id: u8, r: rng&, out_drops: item::ItemStack[>..]&) -> i32 {
    return eval_mob_loot_all_with_looting(kind_id, 0, r, out_drops);
}

fn eval_mob_loot_by_name_with_looting(
    mob_name:      const u8[:],
    looting_level: i32,
    r:             rng&,
    out_drops:     item::ItemStack[>..]&,
) -> i32 {
    let kid = c_mob_kind_from_name(mob_name);
    if kid < 0 { return 0; }
    return eval_mob_loot_all_with_looting(kid as u8, looting_level, r, out_drops);
}

fn eval_mob_loot_by_name(mob_name: const u8[:], r: rng&, out_drops: item::ItemStack[>..]&) -> i32 {
    return eval_mob_loot_by_name_with_looting(mob_name, 0, r, out_drops);
}

fn eval_mob_loot_with_looting(kind_id: u8, looting_level: i32, r: rng&) -> LootDrop {
    g_single_drop_buf.clear();
    let xp = eval_mob_loot_all_with_looting(kind_id, looting_level, r, g_single_drop_buf);
    if g_single_drop_buf.len > 0 {
        return LootDrop { stack: g_single_drop_buf[0], xp: xp };
    }
    return LootDrop { stack: item::empty_stack(), xp: xp };
}

// Mob death loot table indexed by mob::kind_to_id (0=Cow..17=Piglin, 18=Husk..27=Witch).
fn eval_mob_loot(kind_id: u8, r: rng&) -> LootDrop {
    return eval_mob_loot_with_looting(kind_id, 0, r);
}

// --- MB12: Official 26.3 Mob Loot Predicates (killed_by_player, on_fire smelting, equipment drops, doMobLoot) ---

const EQUIP_BASE_DROP_BPS:    i32 = 850; // 8.5%
const EQUIP_LOOTING_STEP_BPS: i32 = 100; // +1% per Looting level

fn smelt_food_item(item_id: u16) -> u16 {
    if item_id == item::ITEM_AIR { return item_id; }
    ensure_loot_ids();
    if item_id == g_item_beef { return g_item_cooked_beef; }
    if item_id == g_item_porkchop { return g_item_cooked_porkchop; }
    if item_id == g_item_mutton { return g_item_cooked_mutton; }
    if item_id == g_item_chicken { return g_item_cooked_chicken; }
    if item_id == g_item_rabbit { return g_item_cooked_rabbit; }
    if item_id == g_item_cod { return g_item_cooked_cod; }
    if item_id == g_item_salmon { return g_item_cooked_salmon; }
    if item_id == g_item_potato { return g_item_baked_potato; }
    return item_id;
}

fn is_player_kill_only_item(item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    ensure_loot_ids();
    return item_id == g_item_blaze_rod
        || item_id == g_item_spider_eye
        || item_id == g_item_rabbit_foot
        || item_id == g_item_wither_skeleton_skull
        || item_id == g_item_phantom_membrane;
}

fn is_player_kill_only_drop(kind_id: u8, item_id: u16) -> bool {
    if item_id == item::ITEM_AIR { return false; }
    ensure_loot_ids();
    // Witch (27) drops spider_eye even without a player kill (vanilla 1:1).
    if kind_id == 27 { return false; }
    // Zombie (3), Husk (18), Zombie Villager (19) rare iron_ingot/carrot/potato require player kill;
    // Iron Golem (9) iron_ingot does NOT.
    if kind_id == 3 || kind_id == 18 || kind_id == 19 {
        if item_id == g_item_iron_ingot || item_id == g_item_carrot || item_id == g_item_potato {
            return true;
        }
    }
    // Drowned (20) rare copper_ingot requires player kill.
    if kind_id == 20 && item_id == g_item_copper_ingot {
        return true;
    }
    return is_player_kill_only_item(item_id);
}

// Vanilla 26.3 equipment drop roll: 100% if picked up from ground, else 8.5% + 1% per Looting level.
fn should_drop_equipment(picked_up_loot: bool, looting_level: i32, r: rng&) -> bool {
    if picked_up_loot { return true; }
    let lvl = if looting_level > 255 { 255 } else if looting_level < 0 { 0 } else { looting_level };
    let bps = EQUIP_BASE_DROP_BPS + lvl * EQUIP_LOOTING_STEP_BPS;
    if bps >= 10000 { return true; }
    return (r.rand_int(10000) as i32) < bps;
}

// Full vanilla 26.3 mob loot evaluator enforcing doMobLoot, killed_by_player, on_fire smelting,
// Looting enchantment, and naturally spawned equipment XP (+1..3 per piece).
fn eval_mob_loot_full(
    kind_id:             u8,
    looting_level:       i32,
    killed_by_player:    bool,
    on_fire:             bool,
    do_mob_loot:         bool,
    natural_equip_count: i32,
    r:                   rng&,
    out_drops:           item::ItemStack[>..]&,
) -> i32 {
    if !do_mob_loot {
        return 0;
    }
    g_mob_raw_drops_buf.clear();
    let eff_looting = if killed_by_player { looting_level } else { 0 };
    let base_xp = eval_mob_loot_all_with_looting(kind_id, eff_looting, r, g_mob_raw_drops_buf);
    for d in g_mob_raw_drops_buf {
        if !killed_by_player && is_player_kill_only_drop(kind_id, d.item_id) {
            continue;
        }
        var out_id = d.item_id;
        if on_fire {
            let cooked = smelt_food_item(out_id);
            if cooked != item::ITEM_AIR {
                out_id = cooked;
            }
        }
        out_drops.push(item::ItemStack { item_id: out_id, count: d.count });
    }
    if !killed_by_player {
        return 0;
    }
    var xp = base_xp;
    let eq_cnt = if natural_equip_count > 6 { 6 } else if natural_equip_count < 0 { 0 } else { natural_equip_count };
    for _ in eq_cnt {
        xp += 1 + (r.rand_int(3) as i32);
    }
    return xp;
}
