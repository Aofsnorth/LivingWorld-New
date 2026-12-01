// Edition-agnostic vanilla Minecraft 26.3 item registry (all 1,658 items) and flat ItemStack value type.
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
    name:            u8[..32],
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

fn empty_stack() -> ItemStack {
    return ItemStack { item_id: 0, count: 0, durability: 0 };
}

fn is_empty(s: ItemStack) -> bool {
    return s.item_id == ITEM_AIR || s.count == 0;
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
    var full_name: u8[>..] = [];
    c_item_append_name(eff_id, full_name);
    var short_name: u8[..32] = [];
    let n = if full_name.len < 32 { full_name.len } else { 32 };
    for i in n { short_name.push(full_name[i]); }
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

// Vanilla Java 26.3 max durability for tools, weapons, armor, and utility items (0 = non-damageable).
fn max_durability(id: u16) -> i32 {
    if id == ITEM_AIR || id >= c_item_count() { return 0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);

    // Armor pieces
    if has_suffix(name, "_helmet") {
        if name == "minecraft:leather_helmet" { return 55; }
        if name == "minecraft:golden_helmet" { return 77; }
        if name == "minecraft:copper_helmet" { return 121; }
        if name == "minecraft:chainmail_helmet" || name == "minecraft:iron_helmet" { return 165; }
        if name == "minecraft:turtle_helmet" { return 275; }
        if name == "minecraft:diamond_helmet" { return 363; }
        if name == "minecraft:netherite_helmet" { return 407; }
    }
    if has_suffix(name, "_chestplate") {
        if name == "minecraft:leather_chestplate" { return 80; }
        if name == "minecraft:golden_chestplate" { return 112; }
        if name == "minecraft:copper_chestplate" { return 176; }
        if name == "minecraft:chainmail_chestplate" || name == "minecraft:iron_chestplate" { return 240; }
        if name == "minecraft:diamond_chestplate" { return 528; }
        if name == "minecraft:netherite_chestplate" { return 592; }
    }
    if has_suffix(name, "_leggings") {
        if name == "minecraft:leather_leggings" { return 75; }
        if name == "minecraft:golden_leggings" { return 105; }
        if name == "minecraft:copper_leggings" { return 165; }
        if name == "minecraft:chainmail_leggings" || name == "minecraft:iron_leggings" { return 225; }
        if name == "minecraft:diamond_leggings" { return 495; }
        if name == "minecraft:netherite_leggings" { return 555; }
    }
    if has_suffix(name, "_boots") {
        if name == "minecraft:leather_boots" { return 65; }
        if name == "minecraft:golden_boots" { return 91; }
        if name == "minecraft:copper_boots" { return 143; }
        if name == "minecraft:chainmail_boots" || name == "minecraft:iron_boots" { return 195; }
        if name == "minecraft:diamond_boots" { return 429; }
        if name == "minecraft:netherite_boots" { return 481; }
    }

    // Tiered tools & weapons (wood=59, stone=131, copper=190, iron=250, gold=32, diamond=1561, netherite=2031)
    if has_suffix(name, "_sword") || has_suffix(name, "_pickaxe") || has_suffix(name, "_axe")
        || has_suffix(name, "_shovel") || has_suffix(name, "_hoe") || has_suffix(name, "_spear") {
        if has_prefix(name, "minecraft:wooden_") { return 59; }
        if has_prefix(name, "minecraft:stone_") { return 131; }
        if has_prefix(name, "minecraft:copper_") { return 190; }
        if has_prefix(name, "minecraft:iron_") { return 250; }
        if has_prefix(name, "minecraft:golden_") { return 32; }
        if has_prefix(name, "minecraft:diamond_") { return 1561; }
        if has_prefix(name, "minecraft:netherite_") { return 2031; }
    }

    // Standalone damageable items
    if name == "minecraft:bow" { return 384; }
    if name == "minecraft:crossbow" { return 465; }
    if name == "minecraft:trident" { return 250; }
    if name == "minecraft:mace" { return 500; }
    if name == "minecraft:shield" { return 336; }
    if name == "minecraft:elytra" { return 432; }
    if name == "minecraft:flint_and_steel" { return 64; }
    if name == "minecraft:shears" { return 238; }
    if name == "minecraft:fishing_rod" { return 64; }
    if name == "minecraft:carrot_on_a_stick" { return 25; }
    if name == "minecraft:warped_fungus_on_a_stick" { return 100; }
    if name == "minecraft:brush" { return 64; }
    if name == "minecraft:wolf_armor" { return 64; }
    return 0;
}

fn is_damageable(id: u16) -> bool {
    return max_durability(id) > 0;
}

// Vanilla Java 26.3 fire/lava immunity for item entities (netherite items and ancient debris).
fn is_fire_resistant(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if name == "minecraft:netherite_upgrade_smithing_template" { return false; }
    return has_prefix(name, "minecraft:netherite_") || name == "minecraft:ancient_debris";
}

// Exact vanilla Unbreaking probability that a single durability point is consumed.
// Tools/weapons: 1 / (level + 1); Armor: 0.6 + 0.4 / (level + 1).
fn unbreaking_damage_chance(unbreaking_level: i32, is_armor: bool) -> f64 {
    if unbreaking_level <= 0 { return 1.0; }
    let denom = (unbreaking_level + 1) as f64;
    if is_armor {
        return 0.6 + 0.4 / denom;
    }
    return 1.0 / denom;
}

// Apply durability damage to a stack respecting vanilla Unbreaking odds.
// Returns true if the item broke (and was cleared to empty_stack).
fn damage_stack(stack: ItemStack&, amount: i32, unbreaking_level: i32, r: rng&) -> bool {
    if is_empty(stack) || amount <= 0 { return false; }
    let max_d = max_durability(stack.item_id);
    if max_d <= 0 { return false; }

    let is_arm = armor_slot(stack.item_id) > 0;
    var dmg_applied: i32 = 0;
    for _ in amount {
        var prevented = false;
        if unbreaking_level > 0 {
            if is_arm {
                if r.rand_int(100) >= 60 && r.rand_int(unbreaking_level + 1) > 0 {
                    prevented = true;
                }
            } else {
                if r.rand_int(unbreaking_level + 1) > 0 {
                    prevented = true;
                }
            }
        }
        if !prevented {
            dmg_applied++;
        }
    }

    let next_dmg = stack.durability + dmg_applied;
    if next_dmg >= max_d {
        stack = empty_stack();
        return true;
    }
    stack.durability = next_dmg as i16;
    return false;
}

// Deterministic durability wear helper (no Unbreaking RNG).
// Increments st.durability by amount; clears st to empty_stack and returns true if broken.
fn damage_tool(st: ItemStack&, amount: u16) -> bool {
    if is_empty(st) || amount == 0 { return false; }
    let max_d = max_durability(st.item_id);
    if max_d <= 0 { return false; }
    let next_dmg: i32 = (st.durability as i32) + amount;
    if next_dmg >= max_d {
        st = empty_stack();
        return true;
    }
    st.durability = next_dmg as i16;
    return false;
}

// Vanilla Mending: repairs 2 durability points per 1 XP point.
// Returns remaining XP points not consumed by repair.
fn repair_with_mending(stack: ItemStack&, xp_points: i32) -> i32 {
    if is_empty(stack) || xp_points <= 0 || stack.durability <= 0 {
        return xp_points;
    }
    let cur_dmg = stack.durability as i32;
    let max_repair = xp_points * 2;
    let repaired = if max_repair < cur_dmg { max_repair } else { cur_dmg };
    stack.durability = (cur_dmg - repaired) as i16;
    let xp_used = (repaired + 1) / 2;
    let leftover = xp_points - xp_used;
    return if leftover > 0 { leftover } else { 0 };
}

// Returns true if the item ID is any wood boat, chest boat, bamboo raft, or bamboo chest raft.
fn is_boat_item(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    return has_suffix(name, "_boat") || has_suffix(name, "_raft");
}

// Returns true if the item ID is any chest boat or bamboo chest raft.
fn is_chest_boat_item(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    return has_suffix(name, "_chest_boat") || has_suffix(name, "_chest_raft");
}

// Maps a boat or raft item ID to Bedrock EntityDataKeyVariant (0=oak..9=pale_oak).
fn boat_wood_variant(id: u16) -> i32 {
    if id == ITEM_AIR || id >= c_item_count() { return 0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if has_prefix(name, "minecraft:spruce_") { return 1; }
    if has_prefix(name, "minecraft:birch_") { return 2; }
    if has_prefix(name, "minecraft:jungle_") { return 3; }
    if has_prefix(name, "minecraft:acacia_") { return 4; }
    if has_prefix(name, "minecraft:dark_oak_") { return 5; }
    if has_prefix(name, "minecraft:mangrove_") { return 6; }
    if has_prefix(name, "minecraft:bamboo_") { return 7; }
    if has_prefix(name, "minecraft:cherry_") { return 8; }
    if has_prefix(name, "minecraft:pale_oak_") { return 9; }
    return 0;
}

// Returns true if the item ID is a mob spawn egg (*_spawn_egg).
fn is_spawn_egg(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    return has_suffix(name, "_spawn_egg");
}

// Extracts the canonical mob entity ID ("minecraft:<mob>") from a spawn egg item ID.
fn spawn_egg_mob_name(id: u16, out: u8[>..]&) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if !has_suffix(name, "_spawn_egg") { return false; }
    let trim_len = name.len - 10; // strip "_spawn_egg"
    if trim_len <= 0 { return false; }
    out.append(name[0..trim_len]);
    return true;
}

// Official Java 26.3 armor knockback resistance (0.1 per Netherite player/horse/nautilus armor piece).
fn armor_knockback_resistance(id: u16) -> f64 {
    if id == ITEM_AIR || id >= c_item_count() { return 0.0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if has_prefix(name, "minecraft:netherite_") && armor_slot(id) > 0 {
        return 0.1;
    }
    if name == "minecraft:netherite_horse_armor" || name == "minecraft:netherite_nautilus_armor" {
        return 0.1;
    }
    return 0.0;
}

// Official Java 26.3 body-slot animal armor defense points (wolf/horse/nautilus armor).
fn animal_armor_defense(id: u16) -> f64 {
    if id == ITEM_AIR || id >= c_item_count() { return 0.0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if name == "minecraft:leather_horse_armor" { return 3.0; }
    if name == "minecraft:copper_horse_armor" || name == "minecraft:copper_nautilus_armor" { return 4.0; }
    if name == "minecraft:iron_horse_armor" || name == "minecraft:iron_nautilus_armor" { return 5.0; }
    if name == "minecraft:golden_horse_armor" || name == "minecraft:golden_nautilus_armor" { return 7.0; }
    if name == "minecraft:diamond_horse_armor"
        || name == "minecraft:diamond_nautilus_armor"
        || name == "minecraft:wolf_armor" {
        return 11.0;
    }
    if name == "minecraft:netherite_horse_armor" || name == "minecraft:netherite_nautilus_armor" { return 19.0; }
    return 0.0;
}

// Official Java 26.3 body-slot animal armor toughness (diamond/netherite horse & nautilus armor).
fn animal_armor_toughness(id: u16) -> f64 {
    if id == ITEM_AIR || id >= c_item_count() { return 0.0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if name == "minecraft:diamond_horse_armor" || name == "minecraft:diamond_nautilus_armor" { return 2.0; }
    if name == "minecraft:netherite_horse_armor" || name == "minecraft:netherite_nautilus_armor" { return 3.0; }
    return 0.0;
}

// Official Java 26.3 weapon/tool base attack speed (attacks per second = 4.0 + attribute modifier).
fn weapon_attack_speed(id: u16) -> f64 {
    if id == ITEM_AIR || id >= c_item_count() { return 4.0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if has_suffix(name, "_sword") { return 1.6; }
    if has_suffix(name, "_pickaxe") { return 1.2; }
    if has_suffix(name, "_shovel") { return 1.0; }
    if has_suffix(name, "_axe") {
        if has_prefix(name, "minecraft:wooden_")
            || has_prefix(name, "minecraft:stone_")
            || has_prefix(name, "minecraft:copper_") {
            return 0.8;
        }
        if has_prefix(name, "minecraft:iron_") { return 0.9; }
        return 1.0; // golden, diamond, netherite
    }
    if has_suffix(name, "_hoe") {
        if has_prefix(name, "minecraft:wooden_") || has_prefix(name, "minecraft:golden_") { return 1.0; }
        if has_prefix(name, "minecraft:stone_") || has_prefix(name, "minecraft:copper_") { return 2.0; }
        if has_prefix(name, "minecraft:iron_") { return 3.0; }
        return 4.0; // diamond, netherite
    }
    if has_suffix(name, "_spear") {
        if has_prefix(name, "minecraft:wooden_") { return 4.0 - 2.4615384340286255; }
        if has_prefix(name, "minecraft:stone_") { return 4.0 - 2.666666626930237; }
        if has_prefix(name, "minecraft:copper_") { return 4.0 - 2.8235294818878174; }
        if has_prefix(name, "minecraft:iron_") || has_prefix(name, "minecraft:golden_") {
            return 4.0 - 2.9473683834075928;
        }
        if has_prefix(name, "minecraft:diamond_") { return 4.0 - 3.0476189851760864; }
        if has_prefix(name, "minecraft:netherite_") { return 4.0 - 3.13043475151062; }
    }
    if name == "minecraft:trident" { return 1.1; }
    if name == "minecraft:mace" { return 0.6; }
    return 4.0;
}

// Vanilla Java 26.3 attribute modifier stacking:
// (base + sum_add_value) * (1.0 + sum_add_multiplied_base) * prod_add_multiplied_total.
fn compute_attribute_value(base: f64, add_val: f64, add_mult_base: f64, prod_mult_total: f64) -> f64 {
    return (base + add_val) * (1.0 + add_mult_base) * prod_mult_total;
}

// Vanilla Java 26.3 consumable eat/drink duration in ticks (16t fast, 32t normal, 40t honey_bottle).
fn food_eat_ticks(id: u16) -> i32 {
    if id == ITEM_AIR || id >= c_item_count() { return 0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if name == "minecraft:dried_kelp" { return 16; }
    if name == "minecraft:honey_bottle" { return 40; }
    if name == "minecraft:milk_bucket" || name == "minecraft:potion" || name == "minecraft:ominous_bottle" {
        return 32;
    }
    if is_food(id) { return 32; }
    return 0;
}

fn is_cure_all_consumable(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    return name == "minecraft:milk_bucket";
}

fn is_cure_poison_consumable(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    return name == "minecraft:honey_bottle";
}

// Vanilla Java 26.3 Bundle item weight: 64 / max_stack (max capacity 64; nested bundle adds 4).
fn bundle_item_weight(id: u16) -> i32 {
    if id == ITEM_AIR || id >= c_item_count() { return 0; }
    var name: u8[>..] = [];
    c_item_append_name(id, name);
    if name == "minecraft:bundle" || has_suffix(name, "_bundle") { return 4; }
    let ms = c_item_max_stack(id) as i32;
    if ms <= 0 { return 64; }
    return 64 / ms;
}

// Vanilla Java 26.3 Filled Map width in blocks for scale 0..4 (128, 256, 512, 1024, 2048).
fn map_scale_blocks(scale: i32) -> i32 {
    let s = if scale < 0 { 0 } else if scale > 4 { 4 } else { scale };
    return 128 << s;
}

// Vanilla Java 26.3 Written Book copyability: generation 0 (Original) & 1 (Copy) can be copied; >=2 cannot.
fn written_book_can_copy(generation: i32) -> bool {
    return generation >= 0 && generation < 2;
}
