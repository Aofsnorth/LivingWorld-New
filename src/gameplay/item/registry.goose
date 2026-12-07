// Edition-agnostic vanilla Minecraft 26.3 item registry (all 1,658 items) and flat ItemStack value type.
//
// Public invariants:
// - Canonical item IDs (`u16`) span `0..1657` (`ITEM_AIR = 0`) backed by generated C table `lw_block_table_26_3.c`.
// - `ItemStack` is a flat value type (`item_id`, `count`, `durability`, `potion_id`) with zero heap/data-stack allocation.
namespace item;

import std;
import gameplay.blocks;

// Exact Minecraft Java 26.3 protocol item IDs (0..1657).
const ITEM_AIR:                u16 = 0;
const ITEM_STONE:              u16 = 1;
const ITEM_GRASS_BLOCK:        u16 = 54;
const ITEM_DIRT:               u16 = 55;
const ITEM_COBBLESTONE:        u16 = 62;
const ITEM_OAK_PLANKS:         u16 = 63;
const ITEM_SAND:               u16 = 88;
const ITEM_GRAVEL:             u16 = 92;
const ITEM_OAK_LOG:            u16 = 163;
const ITEM_GLASS:              u16 = 231;
const ITEM_TNT:                u16 = 853;
const ITEM_TORCH:              u16 = 395;
const ITEM_CHEST:              u16 = 404;
const ITEM_CRAFTING_TABLE:     u16 = 405;
const ITEM_FURNACE:            u16 = 407;
const ITEM_REDSTONE_TORCH:     u16 = 825;
const ITEM_REDSTONE_LAMP:      u16 = 854;
const ITEM_REDSTONE:           u16 = 824;
const ITEM_IRON_SHOVEL:        u16 = 1046;
const ITEM_IRON_PICKAXE:       u16 = 1047;
const ITEM_IRON_AXE:           u16 = 1048;
const ITEM_APPLE:              u16 = 1007;
const ITEM_COAL:               u16 = 1010;
const ITEM_DIAMOND:            u16 = 1012;
const ITEM_RAW_IRON:           u16 = 1017;
const ITEM_RAW_GOLD:           u16 = 1021;
const ITEM_IRON_SWORD:         u16 = 1045;
const ITEM_WOODEN_SWORD:       u16 = 1025;
const ITEM_WOODEN_SHOVEL:      u16 = 1026;
const ITEM_WOODEN_PICKAXE:     u16 = 1027;
const ITEM_WOODEN_AXE:         u16 = 1028;
const ITEM_STONE_SWORD:        u16 = 1035;
const ITEM_STONE_SHOVEL:       u16 = 1036;
const ITEM_STONE_PICKAXE:      u16 = 1037;
const ITEM_STONE_AXE:          u16 = 1038;
const ITEM_DIAMOND_SWORD:      u16 = 1050;
const ITEM_DIAMOND_SHOVEL:     u16 = 1051;
const ITEM_DIAMOND_PICKAXE:    u16 = 1052;
const ITEM_DIAMOND_AXE:        u16 = 1053;
const ITEM_STICK:              u16 = 1060;
const ITEM_WHEAT:              u16 = 1066;
const ITEM_BREAD:              u16 = 1067;
const ITEM_DIAMOND_HELMET:     u16 = 1084;
const ITEM_DIAMOND_CHESTPLATE: u16 = 1085;
const ITEM_DIAMOND_LEGGINGS:   u16 = 1086;
const ITEM_DIAMOND_BOOTS:      u16 = 1087;
const ITEM_COOKED_BEEF:        u16 = 1261;
const ITEM_IRON_INGOT:         u16 = 1018;
const ITEM_GOLD_INGOT:         u16 = 1022;

struct ItemProps {
    id:              u16,
    name:            u8[..64],
    max_stack:       u8,
    tool_kind:       blocks::ToolKind,
    tool_tier:       u8,
    mine_speed:      f32,
    attack_damage:   f64,
    armor_points:    f64,
    armor_toughness: f64,
    food_points:     i32,
    food_saturation: f32,
    places_block:    u16,
}

struct ItemStack {
    item_id:    u16 = 0,
    count:      u8  = 0,
    durability: i16 = 0,
    potion_id:  i16 = -1,
}

// Native 1,658-item 26.3 lookup FFI (src/native/data/lw_block_table_26_3.c)
extern fn c_item_count() -> i32 = "lw_item_count";
extern fn c_item_id_by_name(name: const u8[:]) -> u16 = "lw_item_id_by_name";
extern fn c_item_append_name(id: u16, out: u8[>..]&) = "lw_item_append_name";
extern fn c_item_max_stack(id: u16) -> u8 = "lw_item_max_stack";
extern fn c_item_places_block(id: u16) -> u16 = "lw_item_places_block";
extern fn c_item_tool_kind(id: u16) -> u8 = "lw_item_tool_kind";
extern fn c_item_tool_tier(id: u16) -> u8 = "lw_item_tool_tier";
extern fn c_item_mine_speed(id: u16) -> f32 = "lw_item_mine_speed";
extern fn c_item_attack_damage(id: u16) -> f64 = "lw_item_attack_damage";
extern fn c_item_armor_points(id: u16) -> f64 = "lw_item_armor_points";
extern fn c_item_armor_toughness(id: u16) -> f64 = "lw_item_armor_toughness";
extern fn c_item_armor_slot(id: u16) -> u8 = "lw_item_armor_slot";
extern fn c_item_food_points(id: u16) -> i32 = "lw_item_food_points";
extern fn c_item_food_saturation(id: u16) -> f32 = "lw_item_food_saturation";
extern fn c_item_is_food(id: u16) -> bool = "lw_item_is_food";
extern fn c_item_always_edible(id: u16) -> bool = "lw_item_always_edible";
extern fn c_item_is_hoe(id: u16) -> bool = "lw_item_is_hoe";

// Reusable module-level scratch buffer for props() name lookup (cleared before every use).
var _itrg_name_buf: u8[>..] = [];

fn empty_stack() -> ItemStack {
    return ItemStack { item_id: ITEM_AIR, count: 0, durability: 0, potion_id: -1 };
}

fn is_empty(s: ItemStack) -> bool {
    return s.item_id == ITEM_AIR || s.count == 0 || s.item_id >= c_item_count();
}

fn count() -> i32 { return c_item_count(); }
fn id_by_name(name: const u8[:]) -> u16 { return c_item_id_by_name(name); }
fn append_name(id: u16, out: u8[>..]&) { c_item_append_name(id, out); }
fn max_stack(id: u16) -> u8 { return c_item_max_stack(id); }
fn places_block(id: u16) -> u16 { return c_item_places_block(id); }
fn is_food(id: u16) -> bool { return c_item_is_food(id); }
fn always_edible(id: u16) -> bool { return c_item_always_edible(id); }
fn food_points(id: u16) -> i32 { return c_item_food_points(id); }
fn food_saturation(id: u16) -> f32 { return c_item_food_saturation(id); }
fn armor_slot(id: u16) -> u8 { return c_item_armor_slot(id); }
fn is_hoe(id: u16) -> bool { return c_item_is_hoe(id); }

fn props(id: u16) -> ItemProps {
    let eff_id = if id < c_item_count() { id } else { ITEM_AIR };
    _itrg_name_buf.clear();
    c_item_append_name(eff_id, _itrg_name_buf);
    var short_name: u8[..64] = [];
    let n = if _itrg_name_buf.len < 64 { _itrg_name_buf.len } else { 64 };
    for i in n { short_name.push(_itrg_name_buf[i]); }
    return ItemProps {
        id:              eff_id,
        name:            short_name,
        max_stack:       c_item_max_stack(eff_id),
        tool_kind:       blocks::tool_kind_from_u8(c_item_tool_kind(eff_id)),
        tool_tier:       c_item_tool_tier(eff_id),
        mine_speed:      c_item_mine_speed(eff_id),
        attack_damage:   c_item_attack_damage(eff_id),
        armor_points:    c_item_armor_points(eff_id),
        armor_toughness: c_item_armor_toughness(eff_id),
        food_points:     c_item_food_points(eff_id),
        food_saturation: c_item_food_saturation(eff_id),
        places_block:    c_item_places_block(eff_id),
    };
}

fn has_prefix(s: const u8[:], prefix: const u8[:]) -> bool {
    if s.len < prefix.len { return false; }
    for i in prefix.len {
        if s[i] != prefix[i] { return false; }
    }
    return true;
}

fn has_suffix(s: const u8[:], suffix: const u8[:]) -> bool {
    if s.len < suffix.len { return false; }
    let off = s.len - suffix.len;
    for i in suffix.len {
        if s[off + i] != suffix[i] { return false; }
    }
    return true;
}
