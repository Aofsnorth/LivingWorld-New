// Edition-agnostic item category predicates, armor/weapon attributes, consumables, bundles, maps, and books.
//
// Public invariants:
// - Pure deterministic predicates: `ITEM_AIR` and out-of-range IDs (`>= c_item_count()`) safely return `false` / `0` / `0.0`.
// - Fixed Java 26.3 bounds: `BUNDLE_MAX_WEIGHT = 64`, `MAP_MAX_SCALE = 4`, `WRITTEN_BOOK_MAX_COPY_GEN = 2`, `POTION_TYPE_COUNT = 46`.
namespace item;

import std;
import gameplay.item.registry;

const FOOD_EAT_TICKS_FAST:       i32 = 16;
const FOOD_EAT_TICKS_NORMAL:     i32 = 32;
const FOOD_EAT_TICKS_HONEY:      i32 = 40;
const BUNDLE_MAX_WEIGHT:         i32 = 64;
const BUNDLE_NESTED_WEIGHT:      i32 = 4;
const MAP_BASE_WIDTH_BLOCKS:     i32 = 128;
const MAP_MAX_SCALE:             i32 = 4;
const WRITTEN_BOOK_MAX_COPY_GEN: i32 = 2;
const POTION_TYPE_COUNT:         i32 = 46;

// Reusable module-level scratch buffer for leaf item-name queries (cleared before every use).
var _itemprop_name_buf: u8[>..] = [];

// Returns true if the item ID is any wood boat, chest boat, bamboo raft, or bamboo chest raft.
fn is_boat_item(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return has_suffix(_itemprop_name_buf, "_boat") || has_suffix(_itemprop_name_buf, "_raft");
}

// Returns true if the item ID is any chest boat or bamboo chest raft.
fn is_chest_boat_item(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return has_suffix(_itemprop_name_buf, "_chest_boat") || has_suffix(_itemprop_name_buf, "_chest_raft");
}

// Maps a boat or raft item ID to Bedrock EntityDataKeyVariant (0=oak..10=poplar).
fn boat_wood_variant(id: u16) -> i32 {
    if id == ITEM_AIR || id >= c_item_count() { return 0; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    if has_prefix(_itemprop_name_buf, "minecraft:spruce_") { return 1; }
    if has_prefix(_itemprop_name_buf, "minecraft:birch_") { return 2; }
    if has_prefix(_itemprop_name_buf, "minecraft:jungle_") { return 3; }
    if has_prefix(_itemprop_name_buf, "minecraft:acacia_") { return 4; }
    if has_prefix(_itemprop_name_buf, "minecraft:dark_oak_") { return 5; }
    if has_prefix(_itemprop_name_buf, "minecraft:mangrove_") { return 6; }
    if has_prefix(_itemprop_name_buf, "minecraft:bamboo_") { return 7; }
    if has_prefix(_itemprop_name_buf, "minecraft:cherry_") { return 8; }
    if has_prefix(_itemprop_name_buf, "minecraft:pale_oak_") { return 9; }
    if has_prefix(_itemprop_name_buf, "minecraft:poplar_") { return 10; }
    return 0;
}

// Returns true if the item ID is a mob spawn egg (*_spawn_egg).
fn is_spawn_egg(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return has_suffix(_itemprop_name_buf, "_spawn_egg");
}

// Extracts the canonical mob entity ID ("minecraft:<mob>") from a spawn egg item ID.
fn spawn_egg_mob_name(id: u16, out: u8[>..]&) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    if !has_suffix(_itemprop_name_buf, "_spawn_egg") { return false; }
    let trim_len = _itemprop_name_buf.len - 10; // strip "_spawn_egg"
    if trim_len <= 0 { return false; }
    out.append(_itemprop_name_buf[0..trim_len]);
    return true;
}

// Official Java 26.3 armor knockback resistance (0.1 per Netherite player/horse/nautilus armor piece).
fn armor_knockback_resistance(id: u16) -> f64 {
    if id == ITEM_AIR || id >= c_item_count() { return 0.0; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    if has_prefix(_itemprop_name_buf, "minecraft:netherite_") && armor_slot(id) > 0 {
        return 0.1;
    }
    if _itemprop_name_buf == "minecraft:netherite_horse_armor" || _itemprop_name_buf == "minecraft:netherite_nautilus_armor" {
        return 0.1;
    }
    return 0.0;
}

// Official Java 26.3 body-slot animal armor defense points (wolf/horse/nautilus armor).
fn animal_armor_defense(id: u16) -> f64 {
    if id == ITEM_AIR || id >= c_item_count() { return 0.0; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    if _itemprop_name_buf == "minecraft:leather_horse_armor" { return 3.0; }
    if _itemprop_name_buf == "minecraft:copper_horse_armor" || _itemprop_name_buf == "minecraft:copper_nautilus_armor" { return 4.0; }
    if _itemprop_name_buf == "minecraft:iron_horse_armor" || _itemprop_name_buf == "minecraft:iron_nautilus_armor" { return 5.0; }
    if _itemprop_name_buf == "minecraft:golden_horse_armor" || _itemprop_name_buf == "minecraft:golden_nautilus_armor" { return 7.0; }
    if _itemprop_name_buf == "minecraft:diamond_horse_armor"
        || _itemprop_name_buf == "minecraft:diamond_nautilus_armor"
        || _itemprop_name_buf == "minecraft:wolf_armor" {
        return 11.0;
    }
    if _itemprop_name_buf == "minecraft:netherite_horse_armor" || _itemprop_name_buf == "minecraft:netherite_nautilus_armor" { return 19.0; }
    return 0.0;
}

// Official Java 26.3 body-slot animal armor toughness (diamond/netherite horse & nautilus armor).
fn animal_armor_toughness(id: u16) -> f64 {
    if id == ITEM_AIR || id >= c_item_count() { return 0.0; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    if _itemprop_name_buf == "minecraft:diamond_horse_armor" || _itemprop_name_buf == "minecraft:diamond_nautilus_armor" { return 2.0; }
    if _itemprop_name_buf == "minecraft:netherite_horse_armor" || _itemprop_name_buf == "minecraft:netherite_nautilus_armor" { return 3.0; }
    return 0.0;
}

// Official Java 26.3 weapon/tool base attack speed (attacks per second = 4.0 + attribute modifier).
fn weapon_attack_speed(id: u16) -> f64 {
    if id == ITEM_AIR || id >= c_item_count() { return 4.0; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    if has_suffix(_itemprop_name_buf, "_sword") { return 1.6; }
    if has_suffix(_itemprop_name_buf, "_pickaxe") { return 1.2; }
    if has_suffix(_itemprop_name_buf, "_shovel") { return 1.0; }
    if has_suffix(_itemprop_name_buf, "_axe") {
        if has_prefix(_itemprop_name_buf, "minecraft:wooden_")
            || has_prefix(_itemprop_name_buf, "minecraft:stone_")
            || has_prefix(_itemprop_name_buf, "minecraft:copper_") {
            return 0.8;
        }
        if has_prefix(_itemprop_name_buf, "minecraft:iron_") { return 0.9; }
        return 1.0; // golden, diamond, netherite
    }
    if has_suffix(_itemprop_name_buf, "_hoe") {
        if has_prefix(_itemprop_name_buf, "minecraft:wooden_") || has_prefix(_itemprop_name_buf, "minecraft:golden_") { return 1.0; }
        if has_prefix(_itemprop_name_buf, "minecraft:stone_") || has_prefix(_itemprop_name_buf, "minecraft:copper_") { return 2.0; }
        if has_prefix(_itemprop_name_buf, "minecraft:iron_") { return 3.0; }
        return 4.0; // diamond, netherite
    }
    if has_suffix(_itemprop_name_buf, "_spear") {
        if has_prefix(_itemprop_name_buf, "minecraft:wooden_") { return 4.0 - 2.4615384340286255; }
        if has_prefix(_itemprop_name_buf, "minecraft:stone_") { return 4.0 - 2.666666626930237; }
        if has_prefix(_itemprop_name_buf, "minecraft:copper_") { return 4.0 - 2.8235294818878174; }
        if has_prefix(_itemprop_name_buf, "minecraft:iron_") || has_prefix(_itemprop_name_buf, "minecraft:golden_") {
            return 4.0 - 2.9473683834075928;
        }
        if has_prefix(_itemprop_name_buf, "minecraft:diamond_") { return 4.0 - 3.0476189851760864; }
        if has_prefix(_itemprop_name_buf, "minecraft:netherite_") { return 4.0 - 3.13043475151062; }
    }
    if _itemprop_name_buf == "minecraft:trident" { return 1.1; }
    if _itemprop_name_buf == "minecraft:mace" { return 0.6; }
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
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    if _itemprop_name_buf == "minecraft:dried_kelp" { return FOOD_EAT_TICKS_FAST; }
    if _itemprop_name_buf == "minecraft:honey_bottle" { return FOOD_EAT_TICKS_HONEY; }
    if _itemprop_name_buf == "minecraft:milk_bucket" || _itemprop_name_buf == "minecraft:potion" || _itemprop_name_buf == "minecraft:ominous_bottle" {
        return FOOD_EAT_TICKS_NORMAL;
    }
    if is_food(id) { return FOOD_EAT_TICKS_NORMAL; }
    return 0;
}

fn is_cure_all_consumable(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return _itemprop_name_buf == "minecraft:milk_bucket";
}

fn is_cure_poison_consumable(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return _itemprop_name_buf == "minecraft:honey_bottle";
}

// Vanilla Java 26.3 Bundle item weight: 64 / max_stack (max capacity 64; nested bundle adds 4).
fn bundle_item_weight(id: u16) -> i32 {
    if id == ITEM_AIR || id >= c_item_count() { return 0; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    if _itemprop_name_buf == "minecraft:bundle" || has_suffix(_itemprop_name_buf, "_bundle") { return BUNDLE_NESTED_WEIGHT; }
    let ms: i32 = c_item_max_stack(id);
    if ms <= 0 { return BUNDLE_MAX_WEIGHT; }
    if ms >= BUNDLE_MAX_WEIGHT { return 1; }
    return BUNDLE_MAX_WEIGHT / ms;
}

// Vanilla Java 26.3 Filled Map width in blocks for scale 0..4 (128, 256, 512, 1024, 2048).
fn map_scale_blocks(scale: i32) -> i32 {
    let s = if scale < 0 { 0 } else if scale > MAP_MAX_SCALE { MAP_MAX_SCALE } else { scale };
    return MAP_BASE_WIDTH_BLOCKS << s;
}

// Vanilla Java 26.3 Written Book copyability: generation 0 (Original) & 1 (Copy) can be copied; >=2 cannot.
fn written_book_can_copy(generation: i32) -> bool {
    return generation >= 0 && generation < WRITTEN_BOOK_MAX_COPY_GEN;
}

// Returns true for any bottle/splash/lingering potion item.
fn is_potion_item(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return _itemprop_name_buf == "minecraft:potion"
        || _itemprop_name_buf == "minecraft:splash_potion"
        || _itemprop_name_buf == "minecraft:lingering_potion";
}

// Returns true for drinkable bottle potions (regular potion & ominous bottle).
fn is_drinkable_potion(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return _itemprop_name_buf == "minecraft:potion" || _itemprop_name_buf == "minecraft:ominous_bottle";
}

// Returns true for throwable potions (splash_potion & lingering_potion).
fn is_throwable_potion(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return _itemprop_name_buf == "minecraft:splash_potion" || _itemprop_name_buf == "minecraft:lingering_potion";
}

// Returns true if the item is a tipped arrow (carries potion_contents component).
fn is_tipped_arrow(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return _itemprop_name_buf == "minecraft:tipped_arrow";
}

// Returns true for bottled consumables that leave an empty glass_bottle on use.
fn returns_glass_bottle_on_consume(id: u16) -> bool {
    if id == ITEM_AIR || id >= c_item_count() { return false; }
    _itemprop_name_buf.clear();
    c_item_append_name(id, _itemprop_name_buf);
    return _itemprop_name_buf == "minecraft:potion"
        || _itemprop_name_buf == "minecraft:honey_bottle"
        || _itemprop_name_buf == "minecraft:dragon_breath";
}

// Validates all 46 official Minecraft Java 26.3 minecraft:potion registry IDs
// (accepts both "minecraft:<id>" and bare "<id>").
fn is_valid_potion_type(name: const u8[:]) -> bool {
    let key: const u8[:] = if has_prefix(name, "minecraft:") { name[10..] } else { name };
    if key == "awkward" || key == "fire_resistance" || key == "harming" || key == "healing" { return true; }
    if key == "infested" || key == "invisibility" || key == "leaping" || key == "luck" { return true; }
    if key == "mundane" || key == "night_vision" || key == "oozing" || key == "poison" { return true; }
    if key == "regeneration" || key == "slow_falling" || key == "slowness" || key == "strength" { return true; }
    if key == "swiftness" || key == "thick" || key == "turtle_master" || key == "water" { return true; }
    if key == "water_breathing" || key == "weakness" || key == "weaving" || key == "wind_charged" { return true; }
    if key == "long_fire_resistance" || key == "long_invisibility" || key == "long_leaping" { return true; }
    if key == "long_night_vision" || key == "long_poison" || key == "long_regeneration" { return true; }
    if key == "long_slow_falling" || key == "long_slowness" || key == "long_strength" { return true; }
    if key == "long_swiftness" || key == "long_turtle_master" || key == "long_water_breathing" { return true; }
    if key == "long_weakness" { return true; }
    if key == "strong_harming" || key == "strong_healing" || key == "strong_leaping" { return true; }
    if key == "strong_poison" || key == "strong_regeneration" || key == "strong_slowness" { return true; }
    if key == "strong_strength" || key == "strong_swiftness" || key == "strong_turtle_master" { return true; }
    return false;
}
